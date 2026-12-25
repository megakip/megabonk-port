# Megabonk port (work in progress)

A fan-made remake of [Megabonk](https://store.steampowered.com/app/3405340/Megabonk/) in Godot 4.7.2, with a
homebrew loader that runs it on the Nintendo Switch.

**You need your own copy of Megabonk on Steam.** The game's models, textures, sounds and data belong to its developer, so
they are not in this repo or in the download. A small program takes them from your own copy and makes the Switch files.

Not an official project, and not affiliated with the developer of Megabonk or with Nintendo.

## Put it on your Switch

You need:

- a Switch that can run homebrew (custom firmware with the homebrew menu)
- a Windows PC with **Megabonk installed through Steam**
- internet and about 6 GB of free space

Steps:

1. Download **megabonk-switch-builder.zip** from the [latest release](https://github.com/megakip/megabonk-port/releases/latest).
2. Unzip it into a short folder, such as `C:\megabonk-port`.
3. Double-click **MAKE-SWITCH-FILES.bat** and wait until it says READY. It took 17 minutes on my PC.
4. Copy the `switch` folder from `SD-CARD` to the SD card of your Switch.
5. On the Switch: hold **R** while you start any game, then pick **Megabonk** in the homebrew menu. Do not start it from the
   Album, it needs the full memory.

Good to know:

- Windows can say that it protected your PC, because the file is not signed. Click **More info**, then **Run anyway**.
- Nothing gets installed on your PC and your Megabonk folder is only read. Everything stays in the folder you unzipped. Delete
  that folder when you are done.
- Did it stop halfway? Start the .bat again. It goes on where it was.
- It works with Steam build 21750826, the newest one in December 2026. After a game update the program can refuse to start
  until I update it.
- Is Megabonk somewhere else? Open a terminal in the folder and run
  `.\MAKE-SWITCH-FILES.bat --game "D:\path\to\Megabonk"`.
- Problem? Open an [issue](https://github.com/megakip/megabonk-port/issues) and add the log from `work\logs`. On the Switch the
  log is in `switch/megabonk_nx/save/`.

## Status

| Part | State |
|---|---|
| Forest, tier 1-3, with the final boss | playable on PC |
| 21 characters, 30 weapons, tomes, 87 items | in, a few item effects are missing |
| Menus, shop, unlocks, saves | mostly done |
| Desert, Graveyard, challenges | not started |
| Nintendo Switch | it boots and plays, but it is slow when it gets crowded |

Switch numbers from stage 3 at the stock clock: about 60 fps when it is quiet, 27-44 fps with up to 40 enemies and
13-24 fps with 100-220 enemies. The GPU is not the limit. Most of the time goes to GDScript work per hit, per shot and
per effect. Work on the Switch version is paused since October 2026.

## What is in here

| Folder | What |
|---|---|
| `game/` | The Godot project: GDScript, scenes, shaders, and a Rust extension for the enemies (`game/native/mb_core`) |
| `game/CONTRACTS.md` | How the parts of the game talk to each other |
| `loader/` | The Switch loader (C). It starts the official Android build of Godot on the Switch. See `loader/README.md` |
| `scripts/` | Python scripts that convert files from your own copy of the game for Godot |
| `builder/` | `MAKE-SWITCH-FILES.bat` runs this: it gets the tools, runs all the converters and makes the SD card folder |
| `switch/` | Builds the package for the SD card |

The documents are in English. Most comments in the code are still in Dutch. Labels used in them: `[B]` confirmed,
`[M]` measured, `[A]` derived, `[O]` unknown.
Some comments point to `docs/`, `re/` or a README in `game/`. Those are private research notes and are not in this repo.

## Work on it

Run `MAKE-SWITCH-FILES.bat` from the release once. After that `game/` is a complete Godot 4.7.2 project with all its files, and
you can open it in the editor or run it on your PC. A clone of this repo misses two ready-made files in `builder/switch/`
(the loader and the Rust extension). Take them from the release or build them:

- **Rust extension:** `game/native/build_mb_core_android.ps1` (Switch, needs Android NDK r27c) or
  `game/native/build_mb_core.cmd` (Windows, optional: without it the game uses slower GDScript).
- **Loader:** `make` in `loader/`, with devkitA64, libnx, `switch-zlib`, `switch-libexpat` and a Mesa SDK for the Switch in
  `loader/mesa-sdk/` ([danfromtico/mesa-switch](https://github.com/danfromtico/mesa-switch)).

Paths such as `C:\Godot\` and `C:\Android\ndk\` in the build scripts are examples. Change them to yours.

## License and credits

- `loader/` is MIT, see `loader/LICENSE`. It is based on [artslay/galaxian_nx](https://github.com/artslay/galaxian_nx);
  the other credits are in `loader/README.md`, `loader/THIRD_PARTY_NOTICES.md` and `builder/THIRD_PARTY.md`.
- The rest has no license yet, because it is a remake of someone else's game.
- Megabonk, its name, art, sound and design belong to its developer. Like it? Buy the game.
