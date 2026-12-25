# Porter Importer

The Importer for [Porter - GMOD to S&Box](https://steamcommunity.com/sharedfiles/filedetails/?id=3861339293), an s&box addon that plays Garry's Mod addons. It copies the mods you pick in Porter over to s&box.

**[Download Importer.zip](../../releases/latest)**

This repository contains only the Importer. Porter itself is on the [Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3861339293).

## How to use

1. Subscribe to [Porter](https://steamcommunity.com/sharedfiles/filedetails/?id=3861339293) on the Steam Workshop.
2. Download `Importer.zip` and extract the whole zip.
3. Start the Importer and leave its window open:
   - **Windows:** run `Porter Importer.cmd`.
   - **Linux and Steam Deck (beta):** run `sh porter-importer.sh` in a terminal. It needs Python 3. See [LINUX.txt](LINUX.txt).
4. Subscribe to a mod on the Garry's Mod workshop. If it doesn't download, start Garry's Mod once.
5. In s&box, hold **C** and click **Porter - GMOD to S&Box** at the top.
6. Go to **From Garry's Mod** and press the plus on the mod you want.
7. Press **Start mods**.

You need the Importer whenever you add a mod. You can close it while you play.

## Why is it needed?

s&box doesn't let addons read files outside the game's own folder, so a small separate script has to copy your mods over.

## What does it do on my computer?

It is a plain script, not an .exe, and you can read all of it here.

- **It reads** your Garry's Mod addons and where Steam is installed.
- **It writes** the mods you pick to s&box's data folder, and their sounds to `garrysmod/addons/porter_sounds`.
- **It doesn't use the internet.** It can open a workshop page in Steam when you ask for one in Porter.
- `Porter Importer.cmd` starts PowerShell with `-ExecutionPolicy Bypass`. That lets this one script run and doesn't change your Windows settings.

| File | What it is |
| --- | --- |
| `Porter Importer.cmd` | Starts the Importer on Windows |
| `porter-importer.ps1` | The Importer for Windows |
| `porter-importer.sh` | Starts the Importer on Linux |
| `porter-importer.py` | The Importer for Linux |

## Something doesn't work?

Open an [issue](../../issues) with a screenshot of the Importer window. If a mod itself doesn't work, write its name in the comments on the [workshop page](https://steamcommunity.com/sharedfiles/filedetails/?id=3861339293).

---

This is a fan project. It isn't affiliated with Facepunch Studios or Valve.
