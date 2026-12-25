# Porter Importer
#
# s&box doesn't let addons read files outside the game's own data folder, so this small program does the copying.
# It lists the Garry's Mod addons Steam has downloaded, and copies the ones you add in Porter's screen.
# It writes to s&box's data folder (porter and gmod_addons), and to one folder of its own in Garry's Mod:
# garrysmod\addons\porter_sounds. s&box plays sound files only from a game it knows, so the sounds of your mods go
# there. Nothing else in Garry's Mod is changed, and deleting that folder undoes it.
# Leave the window open while you pick mods. Close it whenever you like.
param( [int] $Seconds = 0 )   # stop by itself after this long, for testing
$ErrorActionPreference = 'Stop'

# In its restricted mode PowerShell only runs simple commands, and what follows can't work. That mode is a security
# setting of this computer, so this only says where it comes from and what to do. It doesn't change anything.
if ( $ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage' )
{
    Write-Host ''
    Write-Host '  Porter Importer can''t run: PowerShell is locked down on this computer.' -ForegroundColor Red
    Write-Host "  (language mode: $($ExecutionContext.SessionState.LanguageMode). The execution policy is something else and doesn't change this.)"
    Write-Host ''
    if ( $env:__PSLockdownPolicy )
    {
        Write-Host '  It comes from an environment variable named __PSLockdownPolicy.' -ForegroundColor Yellow
        Write-Host '  You, or a program that hardens Windows, once added it. If this is your own computer and you want PowerShell back:'
        Write-Host '    1. Open Start, type "environment variables" and open "Edit the system environment variables".'
        Write-Host '    2. Press Environment Variables, and look for __PSLockdownPolicy in both lists.'
        Write-Host '    3. Write down its value, delete it, restart the computer and start this again.'
    }
    else
    {
        Write-Host '  It comes from a Windows rule such as App Control, Smart App Control or AppLocker, or from a security program.' -ForegroundColor Yellow
        Write-Host '  If you hardened Windows with a program, undo its PowerShell part there. On a work or school computer, ask who runs it.'
    }
    Write-Host ''
    Write-Host '  You can also leave it as it is and copy mods by hand:'
    Write-Host '    from  Steam\steamapps\workshop\content\4000\(number)\  the .gma file'
    Write-Host '    to    Steam\steamapps\common\sbox\data\facepunch\sandbox\gmod_addons\(number).gma'
    Write-Host '  Then restart s&box, hold C and open Porter.'
    exit 1
}

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Threading;

// Tells Porter's screen that this window is open. It has its own timer, so a long copy doesn't look like a closed window.
public static class PorterPulse
{
    static Timer _timer; static string _path; static int _busy;
    public static volatile int Failed; public static volatile string Error = "";

    public static void Start(string path) { _path = path; Beat(null); _timer = new Timer(Beat, null, 2000, 2000); }

    static void Beat(object x)
    {
        if (Interlocked.Exchange(ref _busy, 1) == 1) return;
        try
        {
            var now = (DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalSeconds.ToString("0", System.Globalization.CultureInfo.InvariantCulture);
            // The game may be reading it just now, so other readers are allowed.
            using (var f = new FileStream(_path, FileMode.OpenOrCreate, FileAccess.Write, FileShare.ReadWrite))
            {
                var b = Encoding.ASCII.GetBytes(now);
                f.Write(b, 0, b.Length); f.SetLength(b.Length);
            }
            Failed = 0;
        }
        catch (Exception e) { Error = e.Message; Failed++; }
        finally { _busy = 0; }
    }
}

public class PorterAddon
{
    public string Title = "";
    public int Tools, Entities, Weapons, Maps, Autorun, Models;

    static string Text(BinaryReader r)
    {
        var b = new List<byte>();
        for (byte c; (c = r.ReadByte()) != 0; ) b.Add(c);
        return Encoding.UTF8.GetString(b.ToArray());
    }

    // Reads the names at the start of a .gma file, which is enough to know what is in it.
    public static PorterAddon Read(Stream s)
    {
        var r = new BinaryReader(s);
        if (Encoding.ASCII.GetString(r.ReadBytes(4)) != "GMAD") throw new Exception("not a .gma file");
        int version = r.ReadByte();
        r.ReadBytes(16);
        if (version > 1) while (Text(r).Length > 0) { }
        var a = new PorterAddon { Title = Text(r) };
        Text(r); Text(r); r.ReadInt32();
        var ents = new HashSet<string>(); var weps = new HashSet<string>();
        while (r.ReadUInt32() != 0)
        {
            var n = Text(r).ToLowerInvariant(); r.ReadInt64(); r.ReadUInt32();
            var p = n.Split('/');
            if (n.StartsWith("lua/entities/") && n.EndsWith(".lua")) ents.Add(p[2].Replace(".lua", ""));
            else if (n.StartsWith("lua/weapons/gmod_tool/stools/") && p.Length == 5 && n.EndsWith(".lua")) a.Tools++;
            else if (n.StartsWith("lua/weapons/") && p[2] != "gmod_tool" && n.EndsWith(".lua")) weps.Add(p[2].Replace(".lua", ""));
            else if (n.StartsWith("lua/autorun/")) a.Autorun++;
            else if (n.StartsWith("maps/") && n.EndsWith(".bsp")) a.Maps++;
            else if (n.EndsWith(".mdl")) a.Models++;
        }
        a.Entities = ents.Count; a.Weapons = weps.Count;
        return a;
    }
}

// Unpacks the compressed files (.bin) that older workshop addons come as. Follows the public LZMA specification.
public class PorterLzma
{
    Stream _in; uint _range, _code; byte[] _dict; int _pos;
    int Bit(ushort[] p, int i)
    {
        uint bound = (_range >> 11) * p[i]; int bit;
        if (_code < bound) { _range = bound; p[i] += (ushort)((2048 - p[i]) >> 5); bit = 0; }
        else { _range -= bound; _code -= bound; p[i] -= (ushort)(p[i] >> 5); bit = 1; }
        Normal(); return bit;
    }
    void Normal() { if (_range < (1u << 24)) { _range <<= 8; _code = (_code << 8) | Next(); } }
    byte Next() { int b = _in.ReadByte(); if (b < 0) throw new Exception("the file ends too early"); return (byte)b; }
    int Tree(ushort[] p, int at, int bits) { int m = 1; for (int i = 0; i < bits; i++) m = (m << 1) + Bit(p, at + m); return m - (1 << bits); }
    int Reverse(ushort[] p, int at, int bits) { int m = 1, s = 0; for (int i = 0; i < bits; i++) { int b = Bit(p, at + m); m = (m << 1) + b; s |= b << i; } return s; }
    static ushort[] Probs(int n) { var p = new ushort[n]; for (int i = 0; i < n; i++) p[i] = 1024; return p; }

    class Lengths { public ushort[] Choice = Probs(2), Low = Probs(16 * 8), Mid = Probs(16 * 8), High = Probs(256); }
    int Length(Lengths l, int ps)
    {
        if (Bit(l.Choice, 0) == 0) return Tree(l.Low, ps * 8, 3);
        if (Bit(l.Choice, 1) == 0) return 8 + Tree(l.Mid, ps * 8, 3);
        return 16 + Tree(l.High, 0, 8);
    }
    byte Back(uint dist) { int i = _pos - (int)dist; if (i < 0) i += _dict.Length; return _dict[i]; }

    public static void Unpack(Stream input, Stream output, long limit) { new PorterLzma().Run(input, output, limit); }

    void Run(Stream input, Stream output, long limit)
    {
        _in = input;
        int d = Next(); if (d >= 225) throw new Exception("not a compressed addon");
        int lc = d % 9; d /= 9; int lp = d % 5, pb = d / 5;
        uint size = 0; for (int i = 0; i < 4; i++) size |= (uint)Next() << (8 * i);
        long left = 0; for (int i = 0; i < 8; i++) left |= (long)Next() << (8 * i);
        bool known = left != -1; if (!known) left = long.MaxValue;
        if (size > (1u << 28)) throw new Exception("not a compressed addon");
        _dict = new byte[Math.Max(size, 4096)];
        Next(); _range = 0xFFFFFFFF; for (int i = 0; i < 4; i++) _code = (_code << 8) | Next();

        var lit = Probs(0x300 << (lc + lp)); var isMatch = Probs(12 * 16); var isRep = Probs(12); var rep0 = Probs(12); var rep1 = Probs(12); var rep2 = Probs(12); var rep0Long = Probs(12 * 16);
        var slots = Probs(4 * 64); var align = Probs(16); var pos = Probs(115 + 14); var len = new Lengths(); var repLen = new Lengths();
        uint r0 = 0, r1 = 0, r2 = 0, r3 = 0; int state = 0; long done = 0;
        left = Math.Min(left, limit);
        while (left > 0)
        {
            int ps = (int)(done & ((1 << pb) - 1));
            if (Bit(isMatch, state * 16 + ps) == 0)
            {
                int prev = done > 0 ? Back(1) : 0;
                int at = 0x300 * (int)(((done & ((1 << lp) - 1)) << lc) + (prev >> (8 - lc)));
                int sym = 1;
                if (state >= 7)
                {
                    int m = Back(r0 + 1);
                    do { int mb = (m >> 7) & 1; m <<= 1; int b = Bit(lit, at + ((1 + mb) << 8) + sym); sym = (sym << 1) | b; if (mb != b) break; } while (sym < 0x100);
                }
                while (sym < 0x100) sym = (sym << 1) | Bit(lit, at + sym);
                Put((byte)sym, output); done++; left--;
                state = state < 4 ? 0 : state < 10 ? state - 3 : state - 6;
                continue;
            }
            int n;
            if (Bit(isRep, state) != 0)
            {
                if (Bit(rep0, state) == 0)
                {
                    if (Bit(rep0Long, state * 16 + ps) == 0) { state = state < 7 ? 9 : 11; Put(Back(r0 + 1), output); done++; left--; continue; }
                }
                else
                {
                    uint x;
                    if (Bit(rep1, state) == 0) x = r1;
                    else { if (Bit(rep2, state) == 0) x = r2; else { x = r3; r3 = r2; } r2 = r1; }
                    r1 = r0; r0 = x;
                }
                n = Length(repLen, ps); state = state < 7 ? 8 : 11;
            }
            else
            {
                r3 = r2; r2 = r1; r1 = r0;
                n = Length(len, ps); state = state < 7 ? 7 : 10;
                int slot = Tree(slots, Math.Min(n, 3) * 64, 6);
                if (slot < 4) r0 = (uint)slot;
                else
                {
                    int direct = (slot >> 1) - 1; r0 = (uint)(2 | (slot & 1)) << direct;
                    if (slot < 14) r0 += (uint)Reverse(pos, (int)r0 - slot, direct);
                    else
                    {
                        uint v = 0;
                        for (int i = 0; i < direct - 4; i++) { _range >>= 1; _code -= _range; uint t = 0 - (_code >> 31); _code += _range & t; Normal(); v = (v << 1) + t + 1; }
                        r0 += v << 4; r0 += (uint)Reverse(align, 0, 4);
                    }
                }
                if (r0 == 0xFFFFFFFF) break;
            }
            if (r0 >= _dict.Length || (r0 >= done)) throw new Exception("the file is damaged");
            for (n += 2; n > 0 && left > 0; n--) { Put(Back(r0 + 1), output); done++; left--; }
        }
        output.Write(_dict, 0, _pos);
    }
    void Put(byte b, Stream output) { _dict[_pos++] = b; if (_pos == _dict.Length) { output.Write(_dict, 0, _pos); _pos = 0; } }
}

public static class PorterFiles
{
    static Stream Open(string path) { return new BufferedStream(new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite), 1 << 16); }

    public static PorterAddon Look(string path)
    {
        using (var f = Open(path))
        {
            if (!path.EndsWith(".bin", StringComparison.OrdinalIgnoreCase)) return PorterAddon.Read(f);
            // The names come first, so the start is enough. A longer list just needs more of it.
            for (long n = 1 << 16; ; n <<= 3)
            {
                f.Position = 0; var m = new MemoryStream();
                PorterLzma.Unpack(f, m, n); m.Position = 0;
                try { return PorterAddon.Read(m); } catch (EndOfStreamException) { if (n > (1 << 26)) throw; }
            }
        }
    }

    // Copies under another name first, so the game never sees half a file.
    public static void Copy(string from, string to)
    {
        var part = to + ".part";
        using (var f = Open(from)) using (var o = File.Create(part))
            if (from.EndsWith(".bin", StringComparison.OrdinalIgnoreCase)) PorterLzma.Unpack(f, o, long.MaxValue); else f.CopyTo(o);
        if (File.Exists(to)) File.Delete(to);
        File.Move(part, to);
    }

    static string Name(BinaryReader r)
    {
        var b = new List<byte>();
        for (byte c; (c = r.ReadByte()) != 0; ) b.Add(c);
        return Encoding.UTF8.GetString(b.ToArray());
    }

    // Puts the sounds of all these mods under root, and takes away the ones it put there for mods that are gone.
    // Returns how many are new, how many went and how many mods could not be read.
    public static int[] Sounds(string mods, string root)
    {
        root = Path.GetFullPath(root);
        var inside = root + "\\sound\\";
        var note = Path.Combine(root, "porter_files.txt");
        var before = new HashSet<string>(File.Exists(note) ? File.ReadAllLines(note) : new string[0], StringComparer.OrdinalIgnoreCase);
        var now = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        int fresh = 0, gone = 0, failed = 0;
        var all = Directory.GetFiles(mods); Array.Sort(all, StringComparer.OrdinalIgnoreCase);
        foreach (var mod in all)
        {
            if (!mod.EndsWith(".gma", StringComparison.OrdinalIgnoreCase)) continue;
            try
            {
                using (var s = Open(mod))
                {
                    var r = new BinaryReader(s);
                    if (Encoding.ASCII.GetString(r.ReadBytes(4)) != "GMAD") throw new Exception("not a .gma file");
                    int version = r.ReadByte(); r.ReadBytes(16);
                    if (version > 1) while (Name(r).Length > 0) { }
                    Name(r); Name(r); Name(r); r.ReadInt32();
                    var names = new List<string>(); var sizes = new List<long>(); var places = new List<long>(); long at = 0;
                    while (r.ReadUInt32() != 0)
                    {
                        var n = Name(r); long size = r.ReadInt64(); r.ReadUInt32();
                        if (size < 0) throw new Exception("the file is damaged");
                        var low = n.ToLowerInvariant();
                        if (low.StartsWith("sound/") && low.IndexOfAny(Path.GetInvalidPathChars()) < 0 && low.IndexOf(':') < 0 && (low.EndsWith(".wav") || low.EndsWith(".mp3") || low.EndsWith(".ogg"))) { names.Add(n); sizes.Add(size); places.Add(at); }
                        at += size;
                    }
                    long start = s.Position;
                    if (start + at > s.Length) throw new Exception("the file is incomplete");
                    for (int i = 0; i < names.Count; i++)
                    {
                        var to = Path.GetFullPath(Path.Combine(root, names[i]));
                        // A mod must not be able to write anywhere else.
                        if (!to.StartsWith(inside, StringComparison.OrdinalIgnoreCase)) continue;
                        if (!now.Add(to.Substring(root.Length + 1))) continue;
                        if (File.Exists(to) && new FileInfo(to).Length == sizes[i]) continue;
                        Directory.CreateDirectory(Path.GetDirectoryName(to));
                        s.Position = start + places[i];
                        using (var o = File.Create(to))
                        {
                            var part = new byte[1 << 16];
                            for (long left = sizes[i]; left > 0; )
                            {
                                int n = s.Read(part, 0, (int)Math.Min(left, part.Length));
                                if (n <= 0) throw new Exception("the file is incomplete");
                                o.Write(part, 0, n); left -= n;
                            }
                        }
                        fresh++;
                    }
                }
            }
            catch (Exception) { failed++; }
        }
        // After a failure nothing is taken away, since that mod may only be busy.
        foreach (var x in before)
        {
            if (now.Contains(x)) continue;
            if (failed > 0) { now.Add(x); continue; }
            var old = Path.GetFullPath(Path.Combine(root, x));
            if (!old.StartsWith(inside, StringComparison.OrdinalIgnoreCase) || !File.Exists(old)) continue;
            try { File.Delete(old); gone++; } catch (IOException) { now.Add(x); }
        }
        if (now.Count > 0 || before.Count > 0)
        {
            Directory.CreateDirectory(root);
            var list = new List<string>(now); list.Sort(StringComparer.OrdinalIgnoreCase);
            File.WriteAllLines(note, list.ToArray());
        }
        return new[] { fresh, gone, failed };
    }
}
'@

# Anything that nobody expected ends here, with words instead of only red text.
trap
{
    Write-Host ''
    Write-Host '  Porter Importer had to stop. Porter will show it as closed.' -ForegroundColor Red
    Write-Host "  $($_.Exception.Message)" -ForegroundColor Yellow
    Write-Host "  (line $($_.InvocationInfo.ScriptLineNumber))"
    Write-Host '  Close this window and start it again. If it happens again, send a picture of this window.'
    exit 1
}

function Write-Whole( [string] $path, [string] $text )
{
    $tmp = "$path.tmp"
    [IO.File]::WriteAllText( $tmp, $text, (New-Object Text.UTF8Encoding $false) )
    try { Move-Item -LiteralPath $tmp -Destination $path -Force } catch { }   # the game was reading it: next time
}

# ---- where things are ----

$steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
if ( -not $steam ) { Write-Host 'Steam was not found on this computer.'; exit 1 }
$libraries = @( $steam )
$vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
if ( Test-Path -LiteralPath $vdf )
{
    $libraries += [regex]::Matches( [IO.File]::ReadAllText( $vdf ), '"path"\s+"([^"]+)"' ) | ForEach-Object { $_.Groups[1].Value -replace '\\\\', '\' }
}
# Steam remembers libraries on drives that are gone or not plugged in. Those are left out.
$there = @()
foreach ( $lib in $libraries )
{
    try { $full = [IO.Path]::GetFullPath( $lib ) } catch { continue }
    if ( [IO.Directory]::Exists( $full ) ) { $there += $full }
    else { Write-Host "  Skipping $full, because it isn't there right now." -ForegroundColor DarkGray }
}
$libraries = @( $there | Sort-Object -Unique )

# An old s&box folder can be left on another drive. The one that is running comes first, then the one Steam has
# installed, then the one played last.
$all = @( $libraries | Where-Object { [IO.Directory]::Exists( (Join-Path $_ 'steamapps\common\sbox') ) } | ForEach-Object {
    $folder = Join-Path $_ 'steamapps\common\sbox'
    $played = [IO.DirectoryInfo] (Join-Path $folder 'logs')
    [pscustomobject] @{
        Folder = $folder
        Installed = [IO.File]::Exists( (Join-Path $_ 'steamapps\appmanifest_590830.acf') )
        Played = $(if ( $played.Exists ) { $played.LastWriteTimeUtc } else { [DateTime]::MinValue })
    }
} )
if ( $all.Count -eq 0 )
{
    Write-Host '  s&box was not found on this computer.' -ForegroundColor Yellow
    Write-Host '  If it is on another drive, plug that drive in and start this again.'
    exit 1
}
$sbox = ($all | Sort-Object Installed, Played -Descending | Select-Object -First 1).Folder
$running = @( Get-Process -Name 'sbox*' -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Path } catch { } } | Where-Object { $_ } )
foreach ( $x in $all ) { if ( $running | Where-Object { $_.StartsWith( "$($x.Folder)\", [StringComparison]::OrdinalIgnoreCase ) } ) { $sbox = $x.Folder; break } }
$data = Join-Path $sbox 'data\facepunch\sandbox'
$porter = Join-Path $data 'porter'
$mods = Join-Path $data 'gmod_addons'
try
{
    [IO.Directory]::CreateDirectory( $porter ) | Out-Null
    [IO.Directory]::CreateDirectory( $mods ) | Out-Null
    $try = Join-Path $porter 'importer_test.tmp'
    [IO.File]::WriteAllText( $try, 'x' )
    [IO.File]::Delete( $try )
}
catch
{
    Write-Host "  Can't write to $data" -ForegroundColor Red
    Write-Host "  $($_.Exception.Message)" -ForegroundColor Yellow
    Write-Host '  Something on this computer keeps programs from writing there, such as folder permissions or an antivirus program.'
    exit 1
}
[PorterPulse]::Start( (Join-Path $porter 'helper.txt') )

$gmod = $libraries | ForEach-Object { Join-Path $_ 'steamapps\common\GarrysMod\garrysmod' } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

# Keeps the sounds in Garry's Mod in line with the mods in Porter.
$script:heard = $null
function Update-Sounds
{
    if ( -not $gmod ) { return }
    $stamp = (Get-ChildItem -LiteralPath $mods -File -Filter '*.gma' | ForEach-Object { "$($_.Name)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" }) -join "`n"
    if ( $stamp -ceq $script:heard ) { return }
    try
    {
        $n = [PorterFiles]::Sounds( $mods, (Join-Path $gmod 'addons\porter_sounds') )
        $script:heard = $stamp
        if ( $n[0] -gt 0 ) { Write-Host "  Added $($n[0]) sounds. Close s&box and start it again to hear them." -ForegroundColor Cyan }
        if ( $n[1] -gt 0 ) { Write-Host "  Took away $($n[1]) sounds of removed mods." }
        if ( $n[2] -gt 0 ) { Write-Host "  Could not read the sounds of $($n[2]) mods." -ForegroundColor Yellow }
    }
    catch
    {
        $script:heard = $stamp
        Write-Host "  Could not copy the sounds: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

# ---- what Garry's Mod has ----

$known = @{}
$told = @{}
function Get-Library
{
    $found = [ordered]@{}
    foreach ( $lib in $libraries )
    {
        # A drive can be unplugged while this is open.
        if ( -not [IO.Directory]::Exists( $lib ) ) { continue }
        try {
        $files = @()
        $workshop = Join-Path $lib 'steamapps\workshop\content\4000'
        if ( Test-Path -LiteralPath $workshop )
        {
            $files += Get-ChildItem -LiteralPath $workshop -Directory | ForEach-Object {
                $id = $_.Name
                Get-ChildItem -LiteralPath $_.FullName -File | Where-Object { $_.Extension -in '.gma', '.bin' } | Select-Object -First 1 | ForEach-Object { @{ Key = $id; File = $_ } }
            }
        }
        $own = Join-Path $lib 'steamapps\common\GarrysMod\garrysmod\addons'
        if ( Test-Path -LiteralPath $own )
        {
            $files += Get-ChildItem -LiteralPath $own -File -Filter '*.gma' | ForEach-Object { @{ Key = ($_.BaseName -replace '[^A-Za-z0-9_-]', '_'); File = $_ } }
        }
        # Some workshop addons are only in Garry's Mod's own cache, named after their workshop number.
        $cache = Join-Path $lib 'steamapps\common\GarrysMod\garrysmod\cache\workshop'
        if ( Test-Path -LiteralPath $cache )
        {
            $files += Get-ChildItem -LiteralPath $cache -File -Filter '*.gma' | ForEach-Object { @{ Key = ($_.BaseName -replace '[^A-Za-z0-9_-]', '_'); File = $_; Cached = $true } }
        }
        $titles = @{}
        foreach ( $x in $files )
        {
            $stamp = "$($x.File.FullName)|$($x.File.Length)|$($x.File.LastWriteTimeUtc.Ticks)"
            if ( -not $known.ContainsKey( $stamp ) )
            {
                try { $known[$stamp] = [PorterFiles]::Look( $x.File.FullName ) } catch { $known[$stamp] = $null }
            }
            $a = $known[$stamp]
            if ( -not $a -or ($x.Cached -and ($found.Contains( $x.Key ) -or $titles[$a.Title])) ) { continue }
            $titles[$a.Title] = $true
            $found[$x.Key] = @{ Path = $x.File.FullName; Size = $x.File.Length; Addon = $a }
        }
        }
        catch { if ( -not $told[$lib] ) { $told[$lib] = $true; Write-Host "  Could not look through ${lib}: $($_.Exception.Message)" -ForegroundColor Yellow } }
    }
    $found
}

Write-Host ''
Write-Host '  Porter Importer' -ForegroundColor Cyan
Write-Host "  s&box: $sbox"
if ( -not $gmod ) { Write-Host '  Garry''s Mod was not found, so there may be no addons to copy.' -ForegroundColor Yellow }
Write-Host '  Looking through your Garry''s Mod addons. With many addons this can take a while...'
$library = Get-Library
Write-Host "  Found $($library.Count). Leave this window open and pick mods in s&box: hold C, then Porter."
Write-Host ''

# ---- work ----

$started = Get-Date
$nextLook = (Get-Date).AddSeconds( 10 )
$listed = $null
$failed = @{}
$blocked = $false
$problem = ''
while ( $true )
{
    try
    {
    if ( (Get-Date) -gt $nextLook )
    {
        try { $library = Get-Library } catch { }
        $nextLook = (Get-Date).AddSeconds( 10 )
    }

    # One line per addon: key|size|entities|weapons|maps|autorun files|models|title|tools
    $text = ($library.GetEnumerator() | ForEach-Object { $a = $_.Value.Addon; "$($_.Key)|$($_.Value.Size)|$($a.Entities)|$($a.Weapons)|$($a.Maps)|$($a.Autorun)|$($a.Models)|$($a.Title -replace '[\r\n|]', ' ')|$($a.Tools)" }) -join "`n"
    if ( $text -cne $listed ) { Write-Whole (Join-Path $porter 'library.txt') $text; $listed = $text }

    $wanted = Join-Path $porter 'wanted.txt'
    if ( Test-Path -LiteralPath $wanted )
    {
        $keys = @()
        try { $keys = [IO.File]::ReadAllText( $wanted ) -split "`n" | ForEach-Object { $_.Trim() } } catch { }
        foreach ( $key in $keys )
        {
            if ( $key -notmatch '^[A-Za-z0-9_-]{1,120}$' -or -not $library.Contains( $key ) -or $failed[$key] ) { continue }
            $to = Join-Path $mods "$key.gma"
            if ( Test-Path -LiteralPath $to ) { continue }
            Write-Host "  Copying $($library[$key].Addon.Title)..."
            try { [PorterFiles]::Copy( $library[$key].Path, $to ) }
            catch { $failed[$key] = $true; Write-Host "  Could not copy it: $($_.Exception.Message)" -ForegroundColor Yellow }
        }
    }

    Update-Sounds

    # Porter can ask to show a workshop page or search. It opens in Steam itself, and nothing else can be opened.
    $open = Join-Path $porter 'open.txt'
    if ( Test-Path -LiteralPath $open )
    {
        $what = ''
        try { $what = [IO.File]::ReadAllText( $open ).Trim(); Remove-Item -LiteralPath $open -Force } catch { }
        if ( $what -match '^id ([0-9]{1,20})$' ) { Start-Process "steam://url/CommunityFilePage/$($Matches[1])" }
        elseif ( $what -match '^search (.{1,100})$' ) { Start-Process "steam://openurl/https://steamcommunity.com/workshop/browse/?appid=4000&searchtext=$([Uri]::EscapeDataString( $Matches[1] ))" }
    }

    if ( [PorterPulse]::Failed -ge 5 -and -not $blocked )
    {
        $blocked = $true
        Write-Host "  Porter can't see this window, because writing to its folder fails: $([PorterPulse]::Error)" -ForegroundColor Yellow
    }
    }
    catch
    {
        # One failed round is no reason to stop. The same problem is told once.
        if ( $_.Exception.Message -ne $problem ) { $problem = $_.Exception.Message; Write-Host "  Something went wrong, trying again: $problem" -ForegroundColor Yellow }
    }
    if ( $Seconds -gt 0 -and ((Get-Date) - $started).TotalSeconds -gt $Seconds ) { break }
    Start-Sleep -Milliseconds 1000
}
