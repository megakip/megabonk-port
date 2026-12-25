# megabonk_nx

Megabonk (the Godot 4.7.2 remake) as real Switch homebrew (`.nro`).

The `.nro` is a loader. It starts the official **Android version of Godot 4.7.2**
(`libgodot_android.so`, ARM64) directly on the Switch. No Windows runs and
nothing is emulated: the Switch executes the Godot code itself. Drawing goes through
Vulkan (Mesa NVK) on the Switch's GPU.

The game itself is an ordinary Godot export of the PC project (`game.pck`). On the
PC, `megabonk/switch/maak_switch_build.ps1` turns it into a single pack
(`assets.nxpack` + `assets.nxidx`); the loader reads that.

## On the SD card

```text
sdmc:/switch/megabonk_nx/
├── megabonk_nx.nro        <- build it yourself, see "Building"
├── libgodot_android.so    <- Godot 4.7.2 android_release.apk: lib/arm64-v8a/
├── libc++_shared.so       <- same
├── assets.nxpack          <- all files of the export, one after another
├── assets.nxidx           <- its table of contents
├── assets/project.binary  <- only for the "pack out of date?" check
├── libmb_core.android.arm64.so <- Rust extension of the remake (game/bin/), if there is one
└── save/                  <- created by the loader itself (config.txt, log, saves)
```

`maak_switch_build.ps1 -SD` puts this in place (and removes an old `game.pck` and old
loose files in `assets/`). To start: hold **R** and start a game
(full memory), then pick Megabonk in the homebrew menu. Do not start it from
the Album.

## config.txt

`save/config.txt`: one key per line, `naam waarde`; a line with `#` at the front
does not count. If a key is missing, the default applies. The loader only writes the
file itself when it does not exist yet; an existing `config.txt` therefore does not get
the new keys automatically: add them yourself.

| Key | Default | What |
|---|---|---|
| `screen_width`, `screen_height` | 1280, 720 | resolution |
| `enable_vulkan` | 1 | 0 = OpenGL ES (nvc0) instead of Vulkan |
| `home_suspend` | 0 | 1 = old HOME behavior (the system freezes the game); by default the loader pauses the game itself |
| `deadzone` | 18 | dead zone of the sticks, percent |
| `assetpack` | 1 | 0 = no pack, loose files |
| `pack_shared_fd` | 1 | every asset handle reads through the one open fd of the pack, without its own `open()`/`close()` on the SD per asset (Godot's "does this file exist?" also cost such an open). The reads take turns; a large block (the map bundle, 41 MB) is read 1 MB at a time, so other threads can get in between. 0 = old way |
| `pack_cache_kb` | 24576 | RAM for small files from the pack (up to 64 KB each: scripts, `.remap`, `.import`, small scenes): after the first read they come from memory. 0 = off |
| `pack_miss_sd` | 2 | a file that is not in the pack: 0 = "does not exist" right away, 1 = also search on the SD in `assets/` (old), 2 = 1 only if `assets/` contains more than `project.binary` |
| `thread_cores` | 1 | where the threads run (see "Threads and cores"). 1 = the loader's own threads move off core 0, except the game thread: the audio feeder to core 2, `main()` and the pad sampler to core 1; the threads of Godot and Mesa keep all cores. 2 = the threads of Godot and Mesa also only on cores 1 and 2 (as `thread_cores 1` was before 19-10). 0 = move nothing (old behavior) |
| `audio_core` | 0 | 1 or 2 = the audio feeder (that is where Godot mixes the sound) on that core, whatever `thread_cores` says. 0 = as `thread_cores`. `thread_cores 0` with `audio_core 2` moves only the feeder |
| `main_core` | 0 | 1 or 2 = `main()` and the pad sampler on that core. 0 = as `thread_cores` |
| `cpu_clock` | 0 | CPU clock while playing in MHz, e.g. `1785` (at most 1785, the FastLoad clock; the default is 1020). More heat and battery use. Lower than 1785 (e.g. `1224`): the loader only sets it once the startup boost goes off, because startup runs on a boost (1785 MHz). 0 = off |
| `load_boost` | 2 | how a load boost makes the CPU faster (see "Load boost"). 2 = only the CPU to 1785 MHz through the clock service (clkrst/pcv, same as `cpu_clock`); the GPU keeps its clock. If that fails, then FastLoad. 1 = FastLoad: CPU 1785 MHz, but the GPU at 76.8 MHz (old behavior). 0 = no boost |
| `worker_threads` | 0 | Godot setting `threading/worker_pool/max_threads` (1..8). 0 = do not set, Godot chooses itself |
| `render_thread` | -1 | Godot setting `rendering/driver/threads/thread_model`: 0 = 1 (Safe, drawing on the game thread), 1 = 2 (separate render thread). -1 = do not set |
| `max_physics_steps` | 4 | Godot setting `physics/common/max_physics_steps_per_frame` (1..16; 0, negative or not a number = 4, above 16 = 16) |
| `ui_mode`, `rendering_method` | desktop, mobile | UI mode; Godot's renderer |

The loader writes the three Godot settings into its own `override.cfg`
(`save/_ovr/`). With the defaults it is exactly as before these keys.

**HOME with `render_thread 1`** (since 25-10): on HOME the loader first waits 80 ms
before it pauses the engine. Godot's own render thread can then still draw the last
frame, and pausing (`onRendererPaused`) writes the GPU's pipeline cache to disk on
the game thread; those must not happen at the same time [A]. No new frame comes after that
(the loop does not step), so 80 ms (well over 2 frames) is enough. In the log:
`>> paused (out of focus) after N frames (render thread: 80 ms wait first)`.

## Test profile (`config_test.txt`)

After `config.txt` the loader also reads `save/config_test.txt`: the same keys, one per
line, and every key in it wins over `config.txt`. The loader never writes this file
and puts nothing from it into `config.txt`. Removing it = back to only `config.txt`.

This way megakip can do all tests in one session, without bringing the SD card to the PC:
the game writes the file itself from the debug menu (tab Beeld;
`BenchGate.write_loader_profile(naam)`, only on the Switch). The profile applies from the
next start of the game.

| Profile | `config_test.txt` |
|---|---|
| `gewoon` | no file (only `config.txt`) |
| `render` | `render_thread 1` |
| `render+kernen` | `render_thread 1`, `thread_cores 2` |
| `render+30` | `render_thread 1`, `max_physics_steps 2` (the game sets VSync 'Half' itself) |

At every start the log shows which keys came from the profile:
`[cfg] profiel: render_thread 1, thread_cores 2 (uit config_test.txt)`, or
`[cfg] profiel: geen (config_test.txt is er niet)`. A wrong number gets the same
default as in `config.txt` (e.g. `thread_cores 9` becomes 0).

## Load boost

During loading the loader makes the CPU faster (1785 MHz instead of 1020).
`load_boost` says how:

- **2 (default since 19-10): only the CPU.** The loader sets the CPU to
  1785 MHz through the clock service (clkrst, on old firmware pcv; the same route
  as `cpu_clock`). The GPU keeps its own clock. After the first time the loader reads
  the clock back; if it is not at 1785, every following boost is FastLoad (line
  `[clock] load_boost 2: ...` in the log). Not tested on the Switch [O].
  FastLoad also raises the memory clock (1600 MHz); this boost does not.
- **1: FastLoad** (as before 19-10): CPU 1785 MHz, but the GPU at 76.8 MHz.
  [M] On 19-10 (test 4) the menu frames took 135-166 ms because of this for as long as
  the boost was on: 10-16 frames at every return to the menu, and twice
  during background loading in the menu.
- **0: no boost**, not at startup either. The `[boost]` lines remain.

When the boost goes on:

- **The game says so itself.** The game prints exactly `[nx] boost 1` (on) and
  `[nx] boost 0` (off), only with `OS.has_feature("switch_nx")`. The loader
  recognizes those lines in the log hook (`__android_log_vprint`, also when the log
  is off). Godot's `print()` arrives there through `AndroidLogger::logv`
  (the only call in `libgodot_android.so`). Safety net: after 60 s without
  `boost 0` the boost goes off by itself. The step in which the game says `boost 0`
  does not count as a new loading pass (the line below): that step was the
  announced loading pass itself (on 19-10 the stage build, 31.8 s and 2861 opens).
  The log then only shows `off (game)`.
- **A loading pass that nobody announced** (a frame of more than 100 ms with
  more than 100 new opens): boost on. After exactly 2 calm frames it goes
  off; the 3rd frame already runs without boost (was 15; on 19-10 this caused
  15-16 frames of 150-183 ms after every loading pass). **But not as FastLoad once
  the game itself has ever said `[nx] boost`**: then the game announces its loading
  passes, and what it does not announce it deliberately loads alongside a drawn screen.
  [M] Test 4: after the `boost 0` of the menu (frame 34), background loading
  turned on FastLoad at frame 79, with frames of 151-166 ms. The CPU boost
  (`load_boost 2`) is allowed: it costs the GPU nothing.
- **Startup.** The loader starts with FastLoad on (before `config.txt` has been read);
  with `load_boost 2` it switches to the CPU boost right after that. It counts no
  calm frames until the big startup frame has passed (the first frame with
  more than 100 opens; on 19-10 frame 2, 11.3 s) and never in the first 3 frames.
  If no such frame comes, it waits at most 10 frames. After that the
  tail above applies.
- With `cpu_clock 1785` a boost is unnecessary: then `[boost]` is only a
  marker and the GPU stays at full speed.

## Threads and cores

The Switch has 4 cores; core 3 belongs to the system. [B] The loader creates its
own threads (the game thread, `main()`, the pad sampler and the audio feeder) with
`threadCreate(..., 0x2C, -2)`: all on core 0. [M] Test 4 (19-10, the
`[thread]` lines): the threads of Godot (WorkerThread 0-2) and Mesa get mask
0x7 (cores 0-2) and ran on cores 1, 2 and 0. Their priority is 0x3B [B, libnx]:
lower than that of the game thread.

Threads with the same priority on one core only take turns when the
running thread waits (Horizon only rotates priority 59 = 0x3B every 10 ms [A]).
The audio feeder mixes the whole sound of a buffer (Godot's callback). On core 0
it grabs the core as soon as the game thread waits briefly (Jolt, GPU) and holds it
until it is done itself, even if the game thread could already continue [A]. A lower
thread (0x3B) on core 0 does not hold up the game thread: it is preempted right away.

- `thread_cores 1` (default since 19-10): the feeder to core 2, `main()` and
  the pad sampler to core 1. The game thread keeps core 0. The threads of Godot and
  Mesa keep cores 0-2: that way they also help on core 0 when the game thread waits (e.g.
  on the Jolt tasks).
- `thread_cores 2`: the threads of Godot and Mesa also only on cores 1 and 2 (the
  old `thread_cores 1`). Then core 0 sits idle when the game thread waits.
- `thread_cores 0`: move nothing.
- `audio_core` / `main_core` 1 or 2: that core for the feeder / for `main()` and
  the pad sampler, whatever `thread_cores` says.

Why `thread_cores 1` can safely be the default: the threads that move
do not call the fake JNI, and call the engine only through Godot's mix callback; on
Android itself that also runs on its own thread (OpenSL). The Godot threads that
can use JNI were already running next to the game thread on cores 1-2 [M]. However,
the JNI list of local references was one stack for all threads: a
`PopLocalFrame` from one thread could free references of another thread.
That list is now per thread (`source/jni_locals.c`; the host test proves it with
8 threads: with the old way, 63 % of the frees released a reference of
another thread). Whether `libgodot_android.so` uses `PushLocalFrame` is [O].
Not tested on the Switch. Check after a run: is the feeder on core 2 (`[thread]
audio ... -> core 2`)? A run of 10 minutes with a swarm, HOME in and out, and
close it once. Problems: `thread_cores 0`, or only `audio_core 2`.

## Log

`save/megabonk_debug.log`; it is written to disk about every second (lines
with `ERROR`, `FAIL` or `!!` right away) and each identical line appears in it at most 20
times. `save/boot_stats.txt` has the startup phases and every frame over 100 ms.

**The previous 5 runs are kept** (since 25-10, `source/log_keep.c`): at every start
the loader shifts the old files up one place, before it begins a new log:
`megabonk_debug.log` becomes `megabonk_debug.1.log` (the previous run), `.1` becomes `.2`, ...
up to `.5`; the oldest (`.5`) is removed. Likewise `boot_stats.txt` -> `boot_stats.1.txt` ...
`boot_stats.5.txt`. Note: every start counts, including a start that hung right away. So copy
them after at most 5 starts.

| Line | Meaning |
|---|---|
| `[godot 41234ms #1180] ...` | a line from the engine; ms on the clock of `boot_stats.txt`, `#` = frame number as in the stall lines |
| `[perf] stall 312 ms @frame 1181 (asset opens=..., from pack=...) io +12 opens (10 ram), 3 miss, open 4 ms, read 20 ms` | a frame over 80 ms, with what that frame did with files: new opens (of which from RAM), misses (files that do not exist, e.g. `x.remap`) and the time in `AAssetManager_open` and `AAsset_read` (`open` also includes the first read of a file that goes into the RAM cache: that happens inside `AAssetManager_open`). At most 80 per phase (the counter starts over when a load boost ends), 2000 per session |
| `[perf] frame 600: ... N stalls > 80 ms since the last line (worst X ms @frame F)` | every 600 frames: totals and the hitches that no longer got their own line |
| `[fps] 120 frames: ...` | average frame time of ordinary frames (at most 100 ms) |
| `[boost] on\|off @frame N (game\|load\|calm\|HOME) (CPU 1785 MHz, the GPU keeps its clock)` | the load boost goes on or off, with the reason; for on also how (`(FastLoad: the GPU on 76.8 MHz)`, or only a marker) |
| `[thread] <soort> ...: core N (ideal I, mask 0x..) -> core M` | which core a thread runs on, and where it moved to (`thread_cores`, `audio_core`, `main_core`) |
| `[audio] mix X ms/s, max Y ms; N calls/s, resample Z ms/s, dry D, core C (10.0 s)` | every 10 s: the time in Godot's mix callback (X ms per second = X/10 % of one core), the longest mix, how often, the conversion to 48 kHz, `dry` = buffers that the hardware found empty (a gap in the sound), and which core the feeder runs on |
| `[clock] ...` | `cpu_clock` and `load_boost 2`: succeeded or not, and how often the system reset the clock |
| `[jni] ...` | the list of local JNI references is full (8192), or more than 32 threads or frames at once (once per kind) |
| `[pack] pack_shared_fd ...`, `[ovr] override.cfg: ...` | which mode of the pack and which Godot settings apply |
| `[cfg] profiel: ...` | which keys came from `save/config_test.txt` (see "Test profile"), or `geen` |
| `[log] earlier runs kept: ...` | the old logs shifted up one place (`megabonk_debug.1.log` = the previous run); how many were shifted |

## Rust extensions (GDExtension)

The remake does heavy computation in Rust: `game/native/mb_core`, a GDExtension. You build the
Android version on the PC with `game/native/build_mb_core_android.ps1` (Android NDK r27c,
API 24); that produces `bin/libmb_core.android.arm64.so` and checks whether the loader can load it.
`maak_switch_build.ps1 -SD` puts it next to the `.nro`.

The engine requests the library with `dlopen`. The loader (`source/ext_loader.c`) then loads it itself: first
next to the `.nro` (`<data_root>/<naam>`, then `/switch/megabonk_nx/<naam>`), otherwise from the asset pack (if
the pack contains the `.so`). It fills in the relocations (only RELATIVE, GLOB_DAT, JUMP_SLOT and ABS64; no
ELF TLS), links the imports to its own table and runs the init array. For the extension it also handles:
pthread keys in one libnx TLS slot (libnx only has 12 per thread), futex for Rust's
Mutex/Condvar (via svcWaitForAddress), getrandom, and stdout/stderr from Rust to the log.

The log has lines with `[ext]`: where the `.so` came from and at which address it sits; on an
error there is `!! [ext]` with the reason. If the `.so` is missing, the game starts without the extension (the engine
reports "Can't open dynamic library").

## Building

Building with `make` requires devkitA64, libnx, the portlibs `switch-zlib` and `switch-libexpat`
(devkitPro pacman) and a Mesa SDK for Horizon, unpacked into `mesa-sdk/` (see
[danfromtico/mesa-switch](https://github.com/danfromtico/mesa-switch); used: Mesa 26.2.4).

## Origin and license

MIT, see `LICENSE`. Based on:

- [artslay/galaxian_nx](https://github.com/artslay/galaxian_nx): the Godot 4.7 loader (Galaxy on Fire);
- [delsonazevedo](https://github.com/delsonazevedo): the original Godot 4 loader for Switch;
- TheFloW, fgsfds and Rinnegatamante: the so-loader technique;
- [danfromtico/mesa-switch](https://github.com/danfromtico/mesa-switch) and NaGaa95: Mesa (NVK, nvc0, EGL) for Horizon;
- Godot Engine (MIT).
