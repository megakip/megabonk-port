/* config.c -- simple configuration parser
 *
 * Copyright (C) 2021 Andy Nguyen, fgsfds
 *
 * This software may be modified and distributed under the terms
 * of the MIT license.  See the LICENSE file for details.
 */

#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <ctype.h>

#include "config.h"
#include "util.h"

// data_root/save_root are compile-time only (not persisted) so they can't go
// stale in config.txt across a rename.
#define CONFIG_VARS \
  CONFIG_VAR_INT(screen_width); \
  CONFIG_VAR_INT(screen_height); \
  CONFIG_VAR_INT(deadzone); \
  CONFIG_VAR_INT(assetpack); \
  CONFIG_VAR_INT(enable_vulkan); \
  CONFIG_VAR_INT(home_suspend); \
  CONFIG_VAR_INT(pack_shared_fd); \
  CONFIG_VAR_INT(pack_cache_kb); \
  CONFIG_VAR_INT(pack_miss_sd); \
  CONFIG_VAR_INT(thread_cores); \
  CONFIG_VAR_INT(audio_core); \
  CONFIG_VAR_INT(main_core); \
  CONFIG_VAR_INT(cpu_clock); \
  CONFIG_VAR_INT(load_boost); \
  CONFIG_VAR_INT(worker_threads); \
  CONFIG_VAR_INT(render_thread); \
  CONFIG_VAR_INT(max_physics_steps); \
  CONFIG_VAR_STR(ui_mode); \
  CONFIG_VAR_STR(rendering_method);

Config config;

// actual screen size that is in use right now
int screen_width = 1280;
int screen_height = 720;

// 1 = a known key (set in config), 0 = unknown (ignored)
static inline int parse_var(const char *name, const char *value) {
  #define CONFIG_VAR_INT(var) if (!strcmp(name, #var)) { config.var = atoi(value); return 1; }
  #define CONFIG_VAR_STR(var) if (!strcmp(name, #var)) { strlcpy(config.var, value, sizeof(config.var)); return 1; }
  CONFIG_VARS
  #undef CONFIG_VAR_INT
  #undef CONFIG_VAR_STR
  return 0;
}

// The "name value" lines of one file ('#' in front = a comment). With `applied`, "name value" of each
// known key is added to it (", " in between; cut off at applied_size). Returns the number of known keys.
static int parse_config_lines(FILE *f, char *applied, size_t applied_size) {
  char line[1024] = { 0 };
  int known = 0;
  do {
    char *name = NULL, *value = NULL, *tmp = NULL;
    if (fgets(line, sizeof(line), f) != NULL) {
      name = line;
      while (*name && isspace((int)*name)) ++name;
      if (name[0] == '#') continue; // skip comments
      for (tmp = name; *tmp && !isspace((int)*tmp); ++tmp);
      if (*tmp != 0) {
        *tmp = 0;
        for (value = tmp + 1; *value && isspace((int)*value); ++value);
        for (tmp = value + strlen(value) - 1; isspace((int)*tmp); --tmp) *tmp = 0;
        if (parse_var(name, value)) {
          known++;
          if (applied && applied_size) {
            const size_t used = strlen(applied);
            snprintf(applied + used, applied_size - used, "%s%s %s", used ? ", " : "", name, value);
          }
        }
      }
    }
  } while (!feof(f));
  return known;
}

static void sanitize_config(void);

int read_config(const char *file) {
  memset(&config, 0, sizeof(Config));
  config.screen_width = 1280; // release default (720p). config.txt overrides either;
  config.screen_height = 720;  // e.g. 960x540 trades sharpness for a locked 60 fps.
  strlcpy(config.data_root, DEFAULT_DATA_ROOT, sizeof(config.data_root));
  strlcpy(config.save_root, DEFAULT_SAVE_ROOT, sizeof(config.save_root));
  config.deadzone = 18; // percent; config.txt "deadzone 0" turns it off
  config.assetpack = 1; // pack loose assets on first boot for faster SD loading
  config.enable_vulkan = 1; // use the Vulkan renderer (NVK) when the driver comes up
  config.home_suspend = 0;  // HOME/sleep: the engine pauses itself (main.c)
  config.pack_shared_fd = 1;    // asset handles read through the pack's one fd (asset_pack.c)
  config.pack_cache_kb = 24576; // small assets (<= 64 KB) stay in RAM, up to 24 MB
  config.pack_miss_sd = 2;      // a file the pack lacks: ask the SD only if assets/ holds more than project.binary
  config.thread_cores = 1;      // the loader's own threads but the game thread on cores 1-2 (nx_tune.c)
  config.audio_core = 0;        // the audio feeder: as thread_cores
  config.main_core = 0;         // main() and the pad sampler: as thread_cores
  config.cpu_clock = 0;         // CPU clock while playing: stock (nx_tune.c)
  config.load_boost = 2;        // load boost: only the CPU (clkrst), the GPU keeps its clock (main.c)
  config.worker_threads = 0;    // override.cfg: Godot picks its worker count itself
  config.render_thread = -1;    // override.cfg: thread_model not written
  config.max_physics_steps = 4; // override.cfg: physics/common/max_physics_steps_per_frame
  strlcpy(config.ui_mode, "desktop", sizeof(config.ui_mode)); // desktop UI by default

  FILE *f = fopen(file, "r");
  if (f == NULL)
    return -1;

  parse_config_lines(f, NULL, 0);
  fclose(f);
  sanitize_config();
  return 0;
}

// The test profile, save/config_test.txt (CONFIG_TEST_NAME; the game's debug menu writes it through
// BenchGate.write_loader_profile, the loader never does): the same "name value" lines as config.txt,
// read after it, so every key it has wins. Nothing of it goes back into config.txt. `applied` gets
// "name value, ..." of the keys it set ("" = none). Returns that number, or -1 without the file.
int read_config_profile(const char *file, char *applied, size_t applied_size) {
  if (applied && applied_size) applied[0] = 0;
  FILE *f = fopen(file, "r");
  if (f == NULL)
    return -1;
  const int known = parse_config_lines(f, applied, applied_size);
  fclose(f);
  sanitize_config();
  return known;
}

// After every file: a typo or an unknown value becomes the old behaviour or the default.
static void sanitize_config(void) {
  if (strcmp(config.ui_mode, "mobile") != 0 && strcmp(config.ui_mode, "desktop") != 0)
    strlcpy(config.ui_mode, "desktop", sizeof(config.ui_mode));
  // a typo (atoi gives 0) or an unknown value: the old behaviour or the default
  if (config.thread_cores < 0 || config.thread_cores > 2) config.thread_cores = 0;
  if (config.audio_core != 1 && config.audio_core != 2) config.audio_core = 0;
  if (config.main_core != 1 && config.main_core != 2) config.main_core = 0;
  if (config.load_boost < 0 || config.load_boost > 2) config.load_boost = 2;
}

int write_config(const char *file) {
  FILE *f = fopen(file, "w");
  if (f == NULL)
    return -1;

  #define CONFIG_VAR_INT(var) fprintf(f, "%s %d\n", #var, config.var)
  #define CONFIG_VAR_STR(var) if (config.var[0]) fprintf(f, "%s %s\n", #var, config.var)
  CONFIG_VARS
  #undef CONFIG_VAR_INT
  #undef CONFIG_VAR_STR

fclose(f);
  return 0;
}
