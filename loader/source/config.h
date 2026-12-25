/* config.h -- Megabonk (Godot 4.7.2) Switch wrapper configuration.
 * Retargeted from artslay's galaxian_nx (Galaxy on Fire, Godot 4.7), itself
 * retargeted from delson's smwr_nx (Godot 4.6) template. MIT license; see LICENSE. */

#ifndef __CONFIG_H__
#define __CONFIG_H__

#include <stddef.h>

// The original Android payload is bundled in the NRO ROMFS at build time.
// Development builds still fall back to loose files next to the NRO.
#define SO_NAME "libgodot_android.so"
#define CXX_SO_NAME "libc++_shared.so"
#define CONFIG_NAME "config.txt"
// test profile next to config.txt: read after it, its keys win (config.c read_config_profile);
// the game writes it (BenchGate.write_loader_profile), the loader only reads it
#define CONFIG_TEST_NAME "config_test.txt"
#define LOG_NAME "megabonk_debug.log"

// DATA_ROOT points at the read-only payload bundled in the NRO. SAVE_ROOT holds
// config, saves, shader caches and runtime overrides on writable SD storage.
// The wrapper falls back to the launch directory when no ROMFS payload exists.
#define DEFAULT_DATA_ROOT "romfs:"
#define DEFAULT_SAVE_ROOT "/switch/megabonk_nx/save"
// where the loose engine files and game.pck live when the launcher gives no cwd
#define APP_DIR "/switch/megabonk_nx"

// absolute so the log lands in the app dir regardless of the launch CWD
#define LOG_PATH DEFAULT_SAVE_ROOT "/megabonk_debug.log"

// Master debug switch: log file (<save_root>/megabonk_debug.log), boot_stats.txt,
// nxlink stdout, and all debugPrintf/[io]/[audio] output. The log is buffered
// (written about once a second, at once for errors/crashes, repeats capped; see
// util.c), so it stays on in release builds; 0 writes no log/stats files at all.
#define DEBUG_LOG 1
// Per-file-operation logging (open/stat/access/fopen). Very noisy and slow
// (one fflush per line during asset loading); requires DEBUG_LOG too.
#define VERBOSE_IO 0

extern int screen_width;
extern int screen_height;

// locale reported to the engine via GodotIO.getLocale. The game doesn't follow it:
// it starts in English and keeps its own choice in user://megabonkLanguageSettings.json.
#define DEVICE_LOCALE "en_US"

typedef struct {
  int screen_width;   // render width  (config.txt); with the GPU/vsync this sets
  int screen_height;  // render height (config.txt); the framerate. Default 1280x720.
  int deadzone;       // analog stick deadzone, percent (0 disables); default 18
  int assetpack;      // 1 (default) = build an on-device pack when data_root is writable.
                      // Bundled ROMFS assets are read directly because ROMFS is read-only.
                      // 0 = always read the loose files.
  int enable_vulkan;  // 1 (default) = use Godot's Vulkan renderer (NVK) when the driver
                      // comes up; 0 = force GLES3. Falls back to GLES3 if the probe fails.
  int home_suspend;   // 0 (default) = HOME/sleep pause the engine between frames and the
                      // system keeps the process running (AppletFocusHandlingMode_NoSuspend);
                      // 1 = the libnx default, the system freezes the process (old behaviour).
  int pack_shared_fd; // 1 (default) = every asset handle reads through the pack's one open
                      // file (no open()/close() on the SD per asset); 0 = one open() per asset.
  int pack_cache_kb;  // RAM for small packed assets (<= 64 KB each), read once and then served
                      // from memory; default 24576 (24 MB), 0 = off.
  int pack_miss_sd;   // a file the pack does not have: 0 = not found at once, 1 = also try the
                      // loose file on the SD (old), 2 (default) = 1 only when <data_root>/assets
                      // holds more than project.binary (the SD build ships nothing else).
  int thread_cores;   // where the threads run (nx_tune.c). 0 = where they were made: the loader's
                      // own threads (game, main, pad sampler, audio feeder) on core 0, Godot's and
                      // Mesa's on cores 0-2 [M]; 1 (default) = the loader's own threads but the game
                      // thread on cores 1-2 (feeder 2, main and pad sampler 1); 2 = also Godot's and
                      // Mesa's threads on cores 1-2 only (core 0 for the game thread alone).
  int audio_core;     // 1 or 2 = the audio feeder on that core, whatever thread_cores says;
                      // 0 (default) = as thread_cores.
  int main_core;      // 1 or 2 = main() and the pad sampler on that core; 0 (default) = as thread_cores.
  int cpu_clock;      // CPU clock while playing, MHz (nx_tune.c); 0 (default) = stock (1020),
                      // e.g. 1785 = what FastLoad uses for loads (the maximum). More heat/battery.
  int load_boost;     // how a load boost raises the CPU (main.c boost_set): 2 (default) = only the
                      // CPU to 1785 MHz through clkrst/pcv, the GPU keeps its clock (FastLoad if
                      // that service fails); 1 = FastLoad (CPU 1785, GPU 76.8 MHz); 0 = no boost.
  // Godot settings the loader writes into its override.cfg (godot_shim.c):
  int worker_threads; // threading/worker_pool/max_threads; 0 (default) = not written (Godot's
                      // own choice); 1..8 = that many worker threads.
  int render_thread;  // rendering/driver/threads/thread_model; -1 (default) = not written,
                      // 0 = 1 (Safe: render on the game thread), 1 = 2 (Separate render thread).
  int max_physics_steps; // physics/common/max_physics_steps_per_frame; default 4 (1..16;
                         // 0, negative or not a number = 4).
  char ui_mode[16];   // "desktop" (default) or "mobile"; controls the game UI/font mode.
                      // Desktop hides mobile touch controls; mobile enables the touch UI.
  char rendering_method[32]; // override the Vulkan render method ("mobile" by default).
  char data_root[256];
  char save_root[256];
} Config;

extern Config config;

int read_config(const char *file);
int write_config(const char *file);
// save/config_test.txt over config.txt: number of keys set (names and values in `applied`), -1 = no file
int read_config_profile(const char *file, char *applied, size_t applied_size);

#endif
