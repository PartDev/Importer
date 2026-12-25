#!/usr/bin/env python3
# Porter Importer for Linux
#
# s&box doesn't let addons read files outside the game's own data folder, so this small program does the copying.
# It lists the Garry's Mod addons Steam has downloaded, and copies the ones you add in Porter's screen.
# It writes to s&box's data folder (porter and gmod_addons), and to one folder of its own in Garry's Mod:
# garrysmod/addons/porter_sounds. s&box plays sound files only from a game it knows, so the sounds of your mods go
# there. Nothing else in Garry's Mod is changed, and deleting that folder undoes it.
# Leave it open while you pick mods. Close it whenever you like. It needs nothing but Python 3.6 or newer.
#
# Options, only needed when something isn't found by itself:
#   --steam FOLDER    where Steam is (the folder that has steamapps in it)
#   --seconds N       stop by itself after this long, for testing
import argparse
import glob
import io
import lzma
import os
import re
import shutil
import struct
import subprocess
import sys
import threading
import time
import urllib.parse

COLORS = sys.stdout.isatty()


def say(text='', color=None):
    code = {'red': '31', 'yellow': '33', 'cyan': '36', 'gray': '90'}.get(color)
    print('\033[%sm%s\033[0m' % (code, text) if COLORS and code else text, flush=True)


class Stop(Exception):
    """Ends the program with words the player can do something with."""


# ---- reading addons ----

class Damaged(Exception):
    pass


def take(f, n):
    b = f.read(n)
    if len(b) != n:
        raise EOFError('the file ends too early')
    return b


def text(f):
    out = bytearray()
    while True:
        c = take(f, 1)
        if c == b'\0':
            return out.decode('utf-8', 'replace')
        out += c


def entries(f):
    """The title and the (name, size) list at the start of a .gma file. Afterwards f stands at the first file."""
    if take(f, 4) != b'GMAD':
        raise Damaged('not a .gma file')
    version = take(f, 1)[0]
    take(f, 16)
    if version > 1:
        while text(f):
            pass
    title = text(f)
    text(f)
    text(f)
    take(f, 4)
    files = []
    while struct.unpack('<I', take(f, 4))[0] != 0:
        name = text(f)
        size = struct.unpack('<q', take(f, 8))[0]
        take(f, 4)
        if size < 0:
            raise Damaged('the file is damaged')
        files.append((name, size))
    return title, files


def packed(path):
    return path.lower().endswith('.bin')


def look(path):
    """What is in an addon, by the names in it: title, entities, weapons, maps, autorun, models, tools."""
    # Older workshop addons are packed (.bin). The names come first, so only the start gets unpacked.
    with (lzma.open(path, 'rb', format=lzma.FORMAT_ALONE) if packed(path) else open(path, 'rb')) as raw:
        title, files = entries(io.BufferedReader(raw, 1 << 16))
    ents, weps = set(), set()
    maps = autorun = models = tools = 0
    for name, _ in files:
        n = name.lower()
        p = n.split('/')
        if n.startswith('lua/entities/') and n.endswith('.lua'):
            ents.add(p[2].replace('.lua', ''))
        elif n.startswith('lua/weapons/gmod_tool/stools/') and len(p) == 5 and n.endswith('.lua'):
            tools += 1
        elif n.startswith('lua/weapons/') and p[2] != 'gmod_tool' and n.endswith('.lua'):
            weps.add(p[2].replace('.lua', ''))
        elif n.startswith('lua/autorun/'):
            autorun += 1
        elif n.startswith('maps/') and n.endswith('.bsp'):
            maps += 1
        elif n.endswith('.mdl'):
            models += 1
    return title, len(ents), len(weps), maps, autorun, models, tools


def copy(source, to):
    """Copies under another name first, so the game never sees half a file."""
    part = to + '.part'
    try:
        with (lzma.open(source, 'rb', format=lzma.FORMAT_ALONE) if packed(source) else open(source, 'rb')) as f:
            with open(part, 'wb') as o:
                shutil.copyfileobj(f, o, 1 << 20)
        os.replace(part, to)
    except BaseException:
        if os.path.exists(part):
            os.remove(part)
        raise


# ---- sounds ----

def sound_name(name):
    """Where a mod's sound goes, or None. A mod must not be able to write anywhere else."""
    # s&box runs through Proton, where the case of a name doesn't matter. Here it does, so all get the same one.
    n = name.replace('\\', '/').lower()
    if not n.startswith('sound/') or not n.endswith(('.wav', '.mp3', '.ogg')):
        return None
    if ':' in n or any(ord(c) < 32 for c in n) or any(p in ('', '.', '..') for p in n.split('/')):
        return None
    return n


def sounds(mods, root):
    """Puts the sounds of all these mods under root, and takes away the ones it put there for mods that are gone.
    Returns how many are new, how many went and how many mods could not be read."""
    root = os.path.realpath(root)
    inside = os.path.join(root, 'sound') + os.sep
    note = os.path.join(root, 'porter_files.txt')
    before = set()
    if os.path.exists(note):
        with open(note, encoding='utf-8') as f:
            before = {x for x in f.read().splitlines() if x}
    now = set()
    fresh = gone = failed = 0
    for mod in sorted(os.listdir(mods), key=str.lower):
        if not mod.lower().endswith('.gma'):
            continue
        try:
            with open(os.path.join(mods, mod), 'rb') as f:
                files = entries(f)[1]
                at = f.tell()
                if at + sum(size for _, size in files) > os.fstat(f.fileno()).st_size:
                    raise Damaged('the file is incomplete')
                for name, size in files:
                    start, at = at, at + size
                    n = sound_name(name)
                    if n is None or n in now:
                        continue
                    to = os.path.join(root, *n.split('/'))
                    # Links inside the folder can't lead it out either.
                    if not (os.path.realpath(to)).startswith(inside):
                        continue
                    now.add(n)
                    if os.path.isfile(to) and os.path.getsize(to) == size:
                        continue
                    os.makedirs(os.path.dirname(to), exist_ok=True)
                    f.seek(start)
                    with open(to, 'wb') as o:
                        left = size
                        while left > 0:
                            b = take(f, min(left, 1 << 16))
                            o.write(b)
                            left -= len(b)
                    fresh += 1
        except (OSError, EOFError, Damaged):
            failed += 1
    # After a failure nothing is taken away, since that mod may only be busy.
    for x in before - now:
        if failed:
            now.add(x)
            continue
        old = os.path.join(root, *x.split('/'))
        if sound_name(x) != x or not os.path.realpath(old).startswith(inside) or not os.path.isfile(old):
            continue
        try:
            os.remove(old)
            gone += 1
        except OSError:
            now.add(x)
    if now or before:
        os.makedirs(root, exist_ok=True)
        with open(note, 'w', encoding='utf-8') as f:
            f.write(''.join(x + '\n' for x in sorted(now)))
    return fresh, gone, failed


# ---- where things are ----

def steam_folders(given=None):
    """Steam's own folder, for the usual package, Flatpak, Snap and Steam Deck."""
    if given:
        return [given]
    home = os.path.expanduser('~')
    data = os.environ.get('XDG_DATA_HOME') or os.path.join(home, '.local', 'share')
    return [
        os.path.join(home, '.steam', 'steam'),
        os.path.join(home, '.steam', 'root'),
        os.path.join(home, '.steam', 'debian-installation'),
        os.path.join(data, 'Steam'),
        os.path.join(home, '.local', 'share', 'Steam'),
        os.path.join(home, '.var', 'app', 'com.valvesoftware.Steam', '.local', 'share', 'Steam'),
        os.path.join(home, '.var', 'app', 'com.valvesoftware.Steam', 'data', 'Steam'),
        os.path.join(home, 'snap', 'steam', 'common', '.local', 'share', 'Steam'),
    ]


def inner(folder, *names):
    """A folder below this one, whatever the case of its name. Old Steam versions wrote SteamApps."""
    for name in names:
        exact = os.path.join(folder, name)
        if not os.path.exists(exact):
            try:
                exact = next((os.path.join(folder, x) for x in os.listdir(folder) if x.lower() == name.lower()), exact)
            except OSError:
                pass
        folder = exact
    return folder


def find_libraries(given=None):
    asked = []
    for steam in steam_folders(given):
        if not os.path.isdir(steam):
            continue
        asked.append(steam)
        for vdf in (inner(steam, 'steamapps', 'libraryfolders.vdf'), os.path.join(steam, 'config', 'libraryfolders.vdf')):
            try:
                with open(vdf, encoding='utf-8', errors='replace') as f:
                    asked += [x.replace('\\\\', '\\') for x in re.findall(r'"path"\s+"([^"]+)"', f.read())]
            except OSError:
                pass
    found = []
    for lib in asked:
        full = os.path.realpath(lib)
        if full in found:
            continue
        if os.path.isdir(full):
            found.append(full)
        else:
            # Steam remembers libraries on drives that are gone or not plugged in.
            say("  Skipping %s, because it isn't there right now." % full, 'gray')
    if not found:
        raise Stop("Steam was not found. If it is somewhere unusual, start this with:  --steam /path/to/Steam")
    return found


def running_games():
    """What the running programs were started with. Under Proton the game's path is in there, not in the program."""
    out = []
    for p in glob.glob('/proc/[0-9]*/cmdline'):
        try:
            with open(p, 'rb') as f:
                line = f.read().replace(b'\0', b' ').decode('utf-8', 'replace').replace('\\', '/')
        except OSError:
            continue
        if 'sbox' in line.lower():
            out.append(line)
    return out


def find_sbox(libraries):
    # An old s&box folder can be left on another drive. The one that is running comes first, then the one Steam has
    # installed, then the one played last.
    lines = running_games()
    ranked = []
    for lib in libraries:
        folder = inner(lib, 'steamapps', 'common', 'sbox')
        if not os.path.isdir(folder):
            continue
        logs = os.path.join(folder, 'logs')
        ranked.append((
            any(folder + '/' in x for x in lines),
            os.path.isfile(inner(lib, 'steamapps', 'appmanifest_590830.acf')),
            os.path.getmtime(logs) if os.path.isdir(logs) else 0,
            folder))
    if not ranked:
        raise Stop('s&box was not found on this computer. If it is on another drive, connect that drive and start this again.')
    return max(ranked)[3]


# ---- the program ----

class Pulse(threading.Thread):
    """Tells Porter's screen that this is open. It has its own thread, so a long copy doesn't look like a closed window."""

    def __init__(self, path):
        super().__init__(daemon=True)
        self.path, self.failed, self.error = path, 0, ''

    def beat(self):
        try:
            with open(self.path, 'w', encoding='ascii') as f:
                f.write(str(int(time.time())))
            self.failed = 0
        except OSError as e:
            self.failed, self.error = self.failed + 1, str(e)

    def run(self):
        while True:
            self.beat()
            time.sleep(2)


def write_whole(path, content):
    tmp = path + '.tmp'
    with open(tmp, 'w', encoding='utf-8', newline='') as f:
        f.write(content)
    os.replace(tmp, path)


def read_request(path):
    """Reads what Porter asks for and takes the note away. None when there is nothing."""
    try:
        with open(path, encoding='utf-8-sig', errors='replace') as f:
            content = f.read()
        os.remove(path)
        return content
    except OSError:
        return None


def show(url):
    """Opens a page in Steam. The environment is the player's own, and nothing goes through a shell."""
    for tool in ('xdg-open', 'steam'):
        if shutil.which(tool):
            subprocess.Popen([tool, url], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
            return
    say('  Could not open it by itself. The page is: %s' % url.replace('steam://openurl/', ''), 'yellow')


class Importer:
    def __init__(self, libraries, sbox):
        self.libraries = libraries
        self.data = inner(sbox, 'data', 'facepunch', 'sandbox')
        self.porter = os.path.join(self.data, 'porter')
        self.mods = os.path.join(self.data, 'gmod_addons')
        self.gmods = [g for g in (inner(x, 'steamapps', 'common', 'GarrysMod', 'garrysmod') for x in libraries) if os.path.isdir(g)]
        self.known, self.told, self.failed = {}, set(), set()
        self.library, self.listed, self.heard = {}, None, None

    def prepare(self):
        try:
            os.makedirs(self.porter, exist_ok=True)
            os.makedirs(self.mods, exist_ok=True)
            test = os.path.join(self.porter, 'importer_test.tmp')
            with open(test, 'w') as f:
                f.write('x')
            os.remove(test)
        except OSError as e:
            raise Stop("Can't write to %s\n  %s\n  Start this as the same user that runs Steam, without sudo." % (self.data, e))

    def candidates(self, lib):
        """(key, file, whether it is from the cache) for every addon in one Steam library."""
        workshop = inner(lib, 'steamapps', 'workshop', 'content', '4000')
        if os.path.isdir(workshop):
            for key in sorted(os.listdir(workshop)):
                folder = os.path.join(workshop, key)
                if os.path.isdir(folder):
                    files = [x for x in sorted(os.listdir(folder)) if x.lower().endswith(('.gma', '.bin'))]
                    if files:
                        yield key, os.path.join(folder, files[0]), False
        game = inner(lib, 'steamapps', 'common', 'GarrysMod', 'garrysmod')
        # Some workshop addons are only in Garry's Mod's own cache, named after their workshop number.
        for folder, cached in ((os.path.join(game, 'addons'), False), (os.path.join(game, 'cache', 'workshop'), True)):
            if os.path.isdir(folder):
                for name in sorted(os.listdir(folder)):
                    if name.lower().endswith('.gma') and os.path.isfile(os.path.join(folder, name)):
                        yield re.sub('[^A-Za-z0-9_-]', '_', name[:-4]), os.path.join(folder, name), cached

    def look_through(self):
        found = {}
        for lib in self.libraries:
            # A drive can go away while this is open.
            if not os.path.isdir(lib):
                continue
            titles = set()
            try:
                for key, path, cached in self.candidates(lib):
                    s = os.stat(path)
                    stamp = (path, s.st_size, s.st_mtime_ns)
                    if stamp not in self.known:
                        try:
                            self.known[stamp] = look(path)
                        except (OSError, EOFError, Damaged, lzma.LZMAError, struct.error):
                            self.known[stamp] = None
                    addon = self.known[stamp]
                    if addon is None or cached and (key in found or addon[0] in titles):
                        continue
                    titles.add(addon[0])
                    found[key] = (path, s.st_size, addon)
            except OSError as e:
                if lib not in self.told:
                    self.told.add(lib)
                    say('  Could not look through %s: %s' % (lib, e), 'yellow')
        self.library = found

    def list_library(self):
        # One line per addon: key|size|entities|weapons|maps|autorun files|models|title|tools
        lines = []
        for key, (_, size, (title, ents, weps, maps, autorun, models, tools)) in self.library.items():
            lines.append('|'.join(str(x) for x in (key, size, ents, weps, maps, autorun, models, re.sub(r'[\r\n|]', ' ', title), tools)))
        content = '\n'.join(lines)
        if content != self.listed:
            write_whole(os.path.join(self.porter, 'library.txt'), content)
            self.listed = content

    def copy_wanted(self):
        try:
            with open(os.path.join(self.porter, 'wanted.txt'), encoding='utf-8-sig', errors='replace') as f:
                keys = [x.strip() for x in f.read().split('\n')]
        except OSError:
            return
        for key in keys:
            if not re.fullmatch('[A-Za-z0-9_-]{1,120}', key) or key not in self.library or key in self.failed:
                continue
            to = os.path.join(self.mods, key + '.gma')
            if os.path.exists(to):
                continue
            path, _, addon = self.library[key]
            say('  Copying %s...' % addon[0])
            try:
                copy(path, to)
            except (OSError, EOFError, lzma.LZMAError) as e:
                self.failed.add(key)
                say('  Could not copy it: %s' % e, 'yellow')

    def update_sounds(self):
        """Keeps the sounds in Garry's Mod in line with the mods in Porter."""
        if not self.gmods:
            return
        stamp = []
        for name in sorted(os.listdir(self.mods)):
            if name.lower().endswith('.gma'):
                s = os.stat(os.path.join(self.mods, name))
                stamp.append((name, s.st_size, s.st_mtime_ns))
        if stamp == self.heard:
            return
        self.heard = stamp
        try:
            fresh, gone, failed = sounds(self.mods, os.path.join(self.gmods[0], 'addons', 'porter_sounds'))
        except OSError as e:
            say('  Could not copy the sounds: %s' % e, 'yellow')
            return
        if fresh:
            say('  Added %d sounds. Close s&box and start it again to hear them.' % fresh, 'cyan')
        if gone:
            say('  Took away %d sounds of removed mods.' % gone)
        if failed:
            say('  Could not read the sounds of %d mods.' % failed, 'yellow')

    def open_pages(self):
        # Porter can ask to show a workshop page or search. It opens in Steam itself, and nothing else can be opened.
        what = read_request(os.path.join(self.porter, 'open.txt'))
        if what is None:
            return
        what = what.strip()
        page, search = re.fullmatch('id ([0-9]{1,20})', what), re.fullmatch('search (.{1,100})', what)
        if page:
            show('steam://url/CommunityFilePage/' + page.group(1))
        elif search:
            show('steam://openurl/https://steamcommunity.com/workshop/browse/?appid=4000&searchtext=' + urllib.parse.quote(search.group(1), safe=''))

    def round(self):
        self.list_library()
        self.copy_wanted()
        self.update_sounds()
        self.open_pages()


def main():
    options = argparse.ArgumentParser(description="Copies Garry's Mod addons to Porter in s&box.")
    options.add_argument('--steam', help='the folder that has steamapps in it')
    options.add_argument('--seconds', type=float, default=0, help='stop by itself after this long')
    options = options.parse_args()

    say()
    say('  Porter Importer', 'cyan')
    if hasattr(os, 'geteuid') and os.geteuid() == 0:
        raise Stop("Please don't start this with sudo or as root. The game couldn't change the files it makes.")
    libraries = find_libraries(options.steam)
    sbox = find_sbox(libraries)
    importer = Importer(libraries, sbox)
    importer.prepare()
    pulse = Pulse(os.path.join(importer.porter, 'helper.txt'))
    pulse.start()
    say('  s&box: %s' % sbox)
    if not importer.gmods:
        say("  Garry's Mod was not found, so there may be no addons to copy.", 'yellow')
    say("  Looking through your Garry's Mod addons. With many addons this can take a while...")
    importer.look_through()
    say('  Found %d. Leave this open and pick mods in s&box: hold C, then Porter.' % len(importer.library))
    say()

    started = looked = time.monotonic()
    problem, blocked = '', False
    while True:
        try:
            if time.monotonic() - looked > 10:
                importer.look_through()
                looked = time.monotonic()
            importer.round()
        except OSError as e:
            # One failed round is no reason to stop. The same problem is told once.
            if str(e) != problem:
                problem = str(e)
                say('  Something went wrong, trying again: %s' % problem, 'yellow')
        if pulse.failed >= 5 and not blocked:
            blocked = True
            say("  Porter can't see this window, because writing to its folder fails: %s" % pulse.error, 'yellow')
        if options.seconds and time.monotonic() - started > options.seconds:
            return
        time.sleep(1)


if __name__ == '__main__':
    try:
        main()
    except KeyboardInterrupt:
        say()
        say('  Porter Importer is closed.')
    except Stop as e:
        say('  %s' % e, 'red')
        sys.exit(1)
