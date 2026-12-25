# Megabonk port (work in progress)

A fan-made remake of [Megabonk](https://store.steampowered.com/app/3405340/Megabonk/) in Godot 4.7.2, with a
homebrew loader that runs it on the Nintendo Switch.

**This is source code only.** There are no models, textures, sounds or game data in this repo, and no playable build.
Those files belong to the maker of Megabonk. You need your own copy of the game.

Not an official project, and not affiliated with the developer of Megabonk or with Nintendo.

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
| `switch/` | Builds the package for the SD card |

Most comments and notes are in Dutch. Labels used in them: `[B]` confirmed, `[M]` measured, `[A]` derived, `[O]` unknown.
Some comments point to `docs/`, `re/` or a README in `game/`. Those are private research notes and are not in this repo.

## Can I run it?

Not straight from this repo yet. The converters in `scripts/` cover most of the game files, but a few inputs (the menu
layouts in `game/data/ui` and the sky textures) were measured from the running game with a tool that is not included.
Without them the menus do not load.

What you can do now is read the code, reuse parts of it, or build the pieces:

- **Rust extension:** `game/native/build_mb_core.cmd` (Windows) or `game/native/build_mb_core_android.ps1` (Switch, needs
  Android NDK r27c).
- **Loader:** `make` in `loader/`, with devkitA64, libnx, `switch-zlib`, `switch-libexpat` and a Mesa SDK for the Switch in
  `loader/mesa-sdk/` ([danfromtico/mesa-switch](https://github.com/danfromtico/mesa-switch)).

Paths such as `C:\Godot\` and `C:\Android\ndk\` in the build scripts are examples. Change them to yours.

## License and credits

- `loader/` is MIT, see `loader/LICENSE`. It is based on [artslay/galaxian_nx](https://github.com/artslay/galaxian_nx);
  the other credits are in `loader/README.md` and `loader/THIRD_PARTY_NOTICES.md`.
- The rest has no license yet, because it is a remake of someone else's game.
- Megabonk, its name, art, sound and design belong to its developer. Like it? Buy the game.
