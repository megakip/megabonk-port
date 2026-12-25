/* main.c -- Megabonk (Godot 4.7.2, official Android engine build) Switch
 * wrapper entry point. Retargeted from galaxian_nx (Galaxy on Fire).
 *
 * Loads the arm64-v8a libc++_shared.so + libgodot_android.so pair, provides a
 * minimal Android-like environment (fake JNI, libc/GLES3/EGL import table),
 * brings up the render context (Vulkan/NVK), and drives the GodotLib lifecycle
 * (initialize/setup/newcontext/resize/step) plus joypad/touch input from the
 * Switch pad and touchscreen.
 *
 * MIT license; see LICENSE. */

#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <switch.h>
#include <EGL/egl.h>
#include <GLES3/gl3.h>

#include "config.h"
#include "util.h"
#include "error.h"
#include "so_util.h"
#include "imports.h"
#include "jni_fake.h"
#include "patch.h"
#include "libc_shim.h"
#include "godot_shim.h"
#include "hotfix.h"
#include "asset_pack.h"
#include "script_patch.h"
#include "ext_loader.h"
#include "log_keep.h"

static void *heap_so_base = NULL;
static size_t heap_so_limit = 0;

so_module cxx_mod, game_mod;

// reserve a slice for the .so loader; the rest is the newlib heap where the
// engine's malloc lands. libgodot_android.so's LOAD zone is ~73 MB and
// libc++_shared.so's ~1.3 MB. Requires full-RAM mode (title override /
// forwarder) for the engine heap.
#define SO_HEAP_RESERVE (88 * 1024 * 1024)
#define CXX_SO_SLICE    (2 * 1024 * 1024)

void __libnx_initheap(void) {
  void *addr;
  size_t size = 0;
  size_t mem_available = 0, mem_used = 0;

  if (envHasHeapOverride()) {
    addr = envGetHeapOverrideAddr();
    size = envGetHeapOverrideSize();
  } else {
    svcGetInfo(&mem_available, InfoType_TotalMemorySize, CUR_PROCESS_HANDLE, 0);
    svcGetInfo(&mem_used, InfoType_UsedMemorySize, CUR_PROCESS_HANDLE, 0);
    if (mem_available > mem_used + 0x200000)
      size = (mem_available - mem_used - 0x200000) & ~0x1FFFFF;
    if (size == 0)
      size = 0x2000000 * 16;
    Result rc = svcSetHeapSize(&addr, size);
    if (R_FAILED(rc))
      diagAbortWithResult(MAKERESULT(Module_Libnx, LibnxError_HeapAllocFailed));
  }

  size_t so_reserve = SO_HEAP_RESERVE;
  if (so_reserve > size / 2)
    so_reserve = size / 2;

  extern char *fake_heap_start;
  extern char *fake_heap_end;
  size_t fake_heap_size = size - so_reserve;
  fake_heap_start = (char *)addr;
  fake_heap_end   = (char *)addr + fake_heap_size;

  heap_so_base = (char *)addr + fake_heap_size;
  heap_so_base = (void *)ALIGN_MEM((uintptr_t)heap_so_base, 0x1000);
  heap_so_limit = (char *)addr + size - (char *)heap_so_base;
}

static void check_syscalls(void) {
  if (!envIsSyscallHinted(0x77)) fatal_error("svcMapProcessCodeMemory is unavailable.");
  if (!envIsSyscallHinted(0x78)) fatal_error("svcUnmapProcessCodeMemory is unavailable.");
  if (!envIsSyscallHinted(0x73)) fatal_error("svcSetProcessMemoryPermission is unavailable.");
  if (envGetOwnProcessHandle() == INVALID_HANDLE) fatal_error("Own process handle is unavailable.");
}

static void check_data(void) {
  struct stat st;
  char path[320];

  snprintf(path, sizeof(path), "%s/%s", config.data_root, SO_NAME);
  if (stat(path, &st) < 0)
    fatal_error("Could not find bundled\n%s.", path);

  snprintf(path, sizeof(path), "%s/%s", config.data_root, CXX_SO_NAME);
  if (stat(path, &st) < 0)
    fatal_error("Could not find bundled\n%s.", path);

  // Megabonk: the whole game is one Godot pack exported from the PC project.
  snprintf(path, sizeof(path), "%s/game.pck", config.data_root);
  if (stat(path, &st) == 0)
    return;

  char assets[320];
  snprintf(assets, sizeof(assets), "%s/assets/project.binary", config.data_root);
  if (stat(assets, &st) < 0)
    fatal_error("Could not find game.pck or\n%s.", assets);
}

// Resolve the app data directory. Prefer the payload bundled in the NRO ROMFS;
// when it is absent, keep supporting the traditional loose-file layout next to
// the NRO for development/testing.
static void resolve_data_root(void) {
  struct stat st;

  char bundled[320];
  snprintf(bundled, sizeof(bundled), "romfs:/%s", SO_NAME);
  if (stat(bundled, &st) == 0) {
    strlcpy(config.data_root, "romfs:", sizeof(config.data_root));
    strlcpy(config.save_root, DEFAULT_SAVE_ROOT, sizeof(config.save_root));
    return;
  }

  char so_fixed[300];
  snprintf(so_fixed, sizeof(so_fixed), "%s/%s", APP_DIR, SO_NAME);
  if (stat(so_fixed, &st) == 0) {
    strlcpy(config.data_root, APP_DIR, sizeof(config.data_root));
    snprintf(config.save_root, sizeof(config.save_root), "%s/save", APP_DIR);
    return;
  }

  char cwd[256];
  if (!getcwd(cwd, sizeof(cwd)) || !cwd[0]) return;
  char *colon = strchr(cwd, ':');
  char *base = colon ? colon + 1 : cwd;
  if (!base[0]) return;
  size_t l = strlen(base);
  while (l > 1 && base[l - 1] == '/') base[--l] = 0;

  char so[300];
  snprintf(so, sizeof(so), "%s/%s", base, SO_NAME);
  if (stat(so, &st) != 0) return;
  strlcpy(config.data_root, base, sizeof(config.data_root));
  snprintf(config.save_root, sizeof(config.save_root), "%s/save", base);
}

#include "vulkan_shim.h"
#include "nx_c11.h"
#include "call_once_shim.h"
#include "nx_tune.h"
static int s_use_vulkan = 0;  // renderer decided once in main(); read when building e_setup args

// CPU fault handler: log WHERE a crash lands (PC/LR + faulting regs) so a
// segfault in NVK / the engine is a log line instead of a silent cut. libnx
// routes hardware exceptions here when a handler + stack are provided.
int main(void);  // code anchor for the fault offset below
static void log_code_addr(const char *tag, uint64_t a); // fwd: symbolizes an addr to godot+off
__attribute__((aligned(16))) unsigned char __nx_exception_stack[0x2000];
unsigned long __nx_exception_stack_size = sizeof(__nx_exception_stack);
void __libnx_exception_handler(ThreadExceptionDump *ctx) {
  // Everything the map needs, in ONE line, first -- if only this prints we can
  // still place PC and LR: nro_base = &main - <main's elf addr>, then subtract.
  unsigned long tp = 0;
  __asm__ volatile("mrs %0, s3_3_c13_c0_2" : "=r"(tp));
  debugPrintf("\n### FAULT PC=0x%lx LR=0x%lx &main=0x%lx FAR=0x%lx ESR=0x%x tp=0x%lx\n",
              (unsigned long)ctx->pc.x, (unsigned long)ctx->lr.x,
              (unsigned long)(uintptr_t)&main, (unsigned long)ctx->far.x,
              (unsigned)ctx->esr, tp);
  debugPrintf("### desc=0x%x X0=0x%lx X1=0x%lx X19=0x%lx SP=0x%lx\n",
              (unsigned)ctx->error_desc, (unsigned long)ctx->cpu_gprs[0].x,
              (unsigned long)ctx->cpu_gprs[1].x, (unsigned long)ctx->cpu_gprs[19].x,
              (unsigned long)ctx->sp.x);
  // Place PC/LR inside libgodot/libc++/wrapper so the crash can be disassembled.
  log_code_addr("PC", (uint64_t)ctx->pc.x);
  log_code_addr("LR", (uint64_t)ctx->lr.x);
}

static void set_screen_size(int w, int h) {
  if (w > 0 && h > 0 && w <= 1920 && h <= 1080) {
    // Explicit override from config.txt (screen_width/screen_height).
    screen_width = w; screen_height = h;
  } else {
    // 720p in both handheld and docked; the console upscales to the TV for free.
    // The framerate here is bounded by the GPU clock, not this resolution: the
    // FastLoad boost had been pinning the GPU at 76.8 MHz during gameplay (a death
    // spiral -- see the boost logic in the step loop). With the GPU back at its
    // stock 384/768 MHz, this renders 2D at 720p comfortably at 60 fps. To trade
    // sharpness for headroom on the heaviest scenes, set a smaller size in
    // config.txt (e.g. 960x540 or 640x360).
    screen_width = 1280; screen_height = 720;
  }
}

// ---------------------------------------------------------------------------
// EGL / GLES3 context (mesa). Godot's android GL path expects an external
// context that is current on the thread that calls step(), so the wrapper
// owns it, exactly like the Java GLSurfaceView does on Android.
// ---------------------------------------------------------------------------

static EGLDisplay s_dpy = EGL_NO_DISPLAY;
static EGLSurface s_surf = EGL_NO_SURFACE;
static EGLContext s_ctx = EGL_NO_CONTEXT;

#ifndef EGL_OPENGL_ES3_BIT
#define EGL_OPENGL_ES3_BIT 0x0040
#endif

static int egl_setup(void) {
  s_dpy = eglGetDisplay(EGL_DEFAULT_DISPLAY);
  if (s_dpy == EGL_NO_DISPLAY) return -1;
  if (eglInitialize(s_dpy, NULL, NULL) == EGL_FALSE) return -2;
  if (eglBindAPI(EGL_OPENGL_ES_API) == EGL_FALSE) return -3;

  const EGLint cfg_attr[] = {
    EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT,
    EGL_SURFACE_TYPE,    EGL_WINDOW_BIT,
    EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
    EGL_DEPTH_SIZE, 24, EGL_STENCIL_SIZE, 8,
    EGL_NONE
  };
  EGLConfig cfg;
  EGLint num = 0;
  if (eglChooseConfig(s_dpy, cfg_attr, &cfg, 1, &num) == EGL_FALSE || num < 1)
    return -4;

  NWindow *win = nwindowGetDefault();
  nwindowSetDimensions(win, screen_width, screen_height);
  s_surf = eglCreateWindowSurface(s_dpy, cfg, (EGLNativeWindowType)win, NULL);
  if (s_surf == EGL_NO_SURFACE) return -5;

  const EGLint ctx_attr[] = { EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE };
  s_ctx = eglCreateContext(s_dpy, cfg, EGL_NO_CONTEXT, ctx_attr);
  if (s_ctx == EGL_NO_CONTEXT) return -6;
  return 0;
}

// ---------------------------------------------------------------------------
// GodotLib native entry points (platform/android/java_godot_lib_jni.h)
// ---------------------------------------------------------------------------

typedef uint8_t jboolean;

static int      (*e_JNI_OnLoad)(void *vm, void *reserved);
// Godot >= 4.5: initialize(godot, asset_mgr, io, net, dirh, fileh, expansion)
static jboolean (*e_initialize)(void *env, void *cls, void *godot, void *asset_mgr,
                                void *io, void *net_utils, void *dir_handler,
                                void *file_handler, jboolean use_apk_expansion);
// Godot <= 4.4: same but with the Activity as the first object argument
static jboolean (*e_initialize44)(void *env, void *cls, void *activity, void *godot,
                                  void *asset_mgr, void *io, void *net_utils,
                                  void *dir_handler, void *file_handler,
                                  jboolean use_apk_expansion);
static int s_glue_44 = 0; // JNI glue generation of the loaded libgodot
static void     (*e_ondestroy)(void *env, void *cls);
static jboolean (*e_setup)(void *env, void *cls, void *cmdline_array, void *tts);
static void     (*e_resize)(void *env, void *cls, void *surface, int w, int h);
static void     (*e_newcontext)(void *env, void *cls, void *surface);
static jboolean (*e_step)(void *env, void *cls);
static void     (*e_key)(void *env, void *cls, int keycode, int unicode, int label, jboolean pressed, jboolean echo);
static void     (*e_joybutton)(void *env, void *cls, int device, int button, jboolean pressed);
static void     (*e_joyaxis)(void *env, void *cls, int device, int axis, float value);
static void     (*e_joyhat)(void *env, void *cls, int device, int hat_x, int hat_y);
static void     (*e_joyconnectionchanged)(void *env, void *cls, int device, jboolean connected, void *name);
static void     (*e_dispatchTouchEvent)(void *env, void *cls, int ev, int pointer, int count, void *positions, jboolean double_tap);
static void     (*e_focusin)(void *env, void *cls);
static void     (*e_focusout)(void *env, void *cls);
static void     (*e_onRendererResumed)(void *env, void *cls);
static void     (*e_onRendererPaused)(void *env, void *cls);
// libgodot exports zstd; we resolve it in resolve_entry_points() (BEFORE
// so_free_temp frees the .so symbol table) and forward the GL/Mesa shader-cache's
// ZSTD_* link imports to it (see the forwarders below). Non-static so the
// forwarders keep external linkage.
size_t          (*e_zstd_decompress)(void *dst, size_t dstCap, const void *src, size_t srcSize) = NULL;
size_t          (*e_zstd_compress)(void *dst, size_t dstCap, const void *src, size_t srcSize, int level) = NULL;
size_t          (*e_zstd_compressbound)(size_t srcSize) = NULL;
unsigned        (*e_zstd_iserror)(size_t code) = NULL;

// The GL libs pull ZSTD_* in at link time (shader-cache compression), but the
// toolchain ships no zstd for this target. The game .so exports zstd and we
// resolve it just above (e_zstd_*, ready before the GL driver comes up), so
// satisfy the link by forwarding these four to it. Null-guarded: if the game
// ever lacks them the cache fails soft instead of crashing.
size_t ZSTD_decompress(void *dst, size_t dstCap, const void *src, size_t srcSize) {
  return e_zstd_decompress ? e_zstd_decompress(dst, dstCap, src, srcSize) : (size_t)-1;
}
size_t ZSTD_compress(void *dst, size_t dstCap, const void *src, size_t srcSize, int level) {
  return e_zstd_compress ? e_zstd_compress(dst, dstCap, src, srcSize, level) : (size_t)-1;
}
size_t ZSTD_compressBound(size_t srcSize) {
  return e_zstd_compressbound ? e_zstd_compressbound(srcSize) : srcSize + (srcSize >> 8) + 512;
}
unsigned ZSTD_isError(size_t code) {
  return e_zstd_iserror ? e_zstd_iserror(code) : 1u;
}

// Perf diagnosis counters (defined in godot_shim.c).
extern int g_asset_open_count, g_asset_pack_open_count;
extern int g_asset_miss_count;                    // failed opens (atomic)
extern int g_asset_ram_count;                     // opens served from the pack's RAM cache (atomic)
extern u64 g_asset_open_ticks, g_asset_read_ticks; // time inside AAssetManager_open / AAsset_read (atomic)

#define G "Java_org_godotengine_godot_GodotLib_"

// Progress callback used by asset_pack.c during the one-time pack build.
void startup_status_update(const char *message) {
  debugPrintf("[pack] %s\n", message ? message : "");
}

static void switch_keyboard_key(int keycode, int unicode, int key_label, int pressed, int echo) {
  if (!e_key) return;
  e_key(fake_env, jni_activity_class(), keycode, unicode, key_label, pressed, echo);
}

static void resolve_entry_points(void) {
  e_JNI_OnLoad           = (void *)so_try_find_addr_rx(&game_mod, "JNI_OnLoad");
  e_initialize           = (void *)so_find_addr_rx(&game_mod, G "initialize");
  e_initialize44         = (void *)e_initialize;
  // initialize() gained/lost the Activity argument across engine versions;
  // hardwareKeyboardConnected only exists on the new-signature builds (4.5+),
  // so use it to pick the calling convention.
  s_glue_44 = so_try_find_addr_rx(&game_mod, G "hardwareKeyboardConnected") == 0;
  debugPrintf("== godot JNI glue: %s-style initialize ==\n", s_glue_44 ? "4.4" : "4.6");
  e_ondestroy            = (void *)so_try_find_addr_rx(&game_mod, G "ondestroy");
  e_setup                = (void *)so_find_addr_rx(&game_mod, G "setup");
  e_resize               = (void *)so_find_addr_rx(&game_mod, G "resize");
  e_newcontext           = (void *)so_find_addr_rx(&game_mod, G "newcontext");
  e_step                 = (void *)so_find_addr_rx(&game_mod, G "step");
  e_key                  = (void *)so_try_find_addr_rx(&game_mod, G "key");
  e_joybutton            = (void *)so_try_find_addr_rx(&game_mod, G "joybutton");
  e_zstd_decompress      = (void *)so_try_find_addr_rx(&game_mod, "ZSTD_decompress"); // for the GL/Mesa shader-cache ZSTD_* imports; symtab is freed later by so_free_temp
  e_zstd_compress        = (void *)so_try_find_addr_rx(&game_mod, "ZSTD_compress");
  e_zstd_compressbound   = (void *)so_try_find_addr_rx(&game_mod, "ZSTD_compressBound");
  e_zstd_iserror         = (void *)so_try_find_addr_rx(&game_mod, "ZSTD_isError");
  e_joyaxis              = (void *)so_try_find_addr_rx(&game_mod, G "joyaxis");
  e_joyhat               = (void *)so_try_find_addr_rx(&game_mod, G "joyhat");
  e_joyconnectionchanged = (void *)so_try_find_addr_rx(&game_mod, G "joyconnectionchanged");
  e_dispatchTouchEvent   = (void *)so_try_find_addr_rx(&game_mod, G "dispatchTouchEvent");
  e_focusin              = (void *)so_try_find_addr_rx(&game_mod, G "focusin");
  e_focusout             = (void *)so_try_find_addr_rx(&game_mod, G "focusout");
  e_onRendererResumed    = (void *)so_try_find_addr_rx(&game_mod, G "onRendererResumed");
  e_onRendererPaused     = (void *)so_try_find_addr_rx(&game_mod, G "onRendererPaused");
  (void)e_key; (void)e_joyhat;
}

// ---------------------------------------------------------------------------
// input: Switch pad + touchscreen -> Godot JoyButton/JoyAxis/touch events.
// The android Java layer translates keycodes into Godot's own enums before
// crossing into native code, so we emit Godot indices directly.
// ---------------------------------------------------------------------------

#define GD_JOY_A 0
#define GD_JOY_B 1
#define GD_JOY_X 2
#define GD_JOY_Y 3
#define GD_JOY_BACK 4
#define GD_JOY_START 6
#define GD_JOY_LSTICK 7
#define GD_JOY_RSTICK 8
#define GD_JOY_L1 9
#define GD_JOY_R1 10
#define GD_JOY_DPAD_UP 11
#define GD_JOY_DPAD_DOWN 12
#define GD_JOY_DPAD_LEFT 13
#define GD_JOY_DPAD_RIGHT 14

#define GD_AXIS_LX 0
#define GD_AXIS_LY 1
#define GD_AXIS_RX 2
#define GD_AXIS_RY 3
#define GD_AXIS_LT 4
#define GD_AXIS_RT 5

static PadState pad;

// label mapping (Switch A -> Godot A, ...): positional Godot JoyButton indices,
// which is what the Android Java layer feeds native. Galaxy on Fire' InputMap
// (project.binary) binds its actions (a/b/x/y, l1/r1/r3, start, menu_*) to these
// same indices, so menus and gameplay work without per-game remapping here.
// Nintendo's physical A/B and X/Y are swapped vs the SDL positions; this table
// maps by physical Switch button to the Godot index at that position.
static struct { u64 sw; int btn; } s_btnmap[] = {
  { HidNpadButton_A,      GD_JOY_A },        // east
  { HidNpadButton_B,      GD_JOY_B },        // south
  { HidNpadButton_X,      GD_JOY_X },        // north
  { HidNpadButton_Y,      GD_JOY_Y },        // west
  { HidNpadButton_L,      GD_JOY_L1 },
  { HidNpadButton_R,      GD_JOY_R1 },
  { HidNpadButton_StickL, GD_JOY_LSTICK },
  { HidNpadButton_StickR, GD_JOY_RSTICK },
  { HidNpadButton_Plus,   GD_JOY_START },
  { HidNpadButton_Minus,  GD_JOY_BACK },
  { HidNpadButton_Up,     GD_JOY_DPAD_UP },
  { HidNpadButton_Down,   GD_JOY_DPAD_DOWN },
  { HidNpadButton_Left,   GD_JOY_DPAD_LEFT },
  { HidNpadButton_Right,  GD_JOY_DPAD_RIGHT },
};

static u64 s_prev_buttons = 0;
static float s_prev_axis[6] = { 99, 99, 99, 99, 99, 99 }; // force initial send

// Input is polled on the game thread right before e_step(). When e_step stalls
// for seconds (shader compile / scene load) the poll doesn't run, so a button
// that is pressed AND released during the stall leaves no edge at the next poll
// and is lost -- which is why "press A to continue" screens hang until a restart.
// A tiny dedicated thread keeps sampling the pad at ~160 Hz during those stalls
// and latches any press into s_pending_down; poll_input() then replays it as a
// clean tap so the game's event-based _input still receives it.
static u64        s_pending_down = 0;  // presses caught by the capture thread (atomic)
static u64        s_synth_held = 0;    // synthetic presses to release on the next poll
static PadState   s_ipad;
static Thread     s_ithread;
static volatile int s_ithread_run = 0;
static volatile int s_focused = 1;     // InFocus per the applet; set by the main loop

static void input_capture_thread(void *arg) {
  (void)arg;
  nx_thread_begin(NX_THREAD_INPUT, "pad sampler");
  while (s_ithread_run) {
    if (!s_focused) { // HOME/sleep: the pad belongs to the system, nothing to catch
      svcSleepThread(50 * 1000000LL);
      continue;
    }
    padUpdate(&s_ipad);
    const u64 down = padGetButtonsDown(&s_ipad);
    if (down) __atomic_or_fetch(&s_pending_down, down, __ATOMIC_RELAXED);
    svcSleepThread(6 * 1000000LL); // ~6 ms
  }
}

// Radial-ish deadzone: the Switch sticks never rest at exactly 0, so without
// this they emit a joyaxis event every frame. That made the game's _input
// handler (scripts/input.gd) fire continuously -- and on the input-config
// screen it throws a GDScript error every call, which with logging on floods
// the SD card and tanks the framerate. Below the deadzone we report a hard 0
// (send_axis de-dups, so it's sent once); above it we rescale so control still
// starts smoothly from the edge of the deadzone.
// Radial-ish deadzone: the Switch sticks never rest at exactly 0, so without
// this they emit a joyaxis event every frame. That made the game's _input
// handler (scripts/input.gd) fire continuously -- flooding the log and hurting
// perf. Below the deadzone we report a hard 0 (send_axis de-dups, so it's sent
// once); above it we rescale so control still starts smoothly from the edge.
// Tunable from config.txt ("deadzone 0"..."deadzone 40", percent; 0 disables).
static float stick_norm(s32 v) {
  float dz = config.deadzone / 100.0f;
  if (dz < 0.0f) dz = 0.0f;
  if (dz > 0.9f) dz = 0.9f;
  float f = v / 32767.0f;
  if (f > 1.0f) f = 1.0f;
  if (f < -1.0f) f = -1.0f;
  if (dz <= 0.0f) return f;
  float a = (f < 0.0f) ? -f : f;
  if (a < dz) return 0.0f;
  float s = (a - dz) / (1.0f - dz);
  return (f < 0.0f) ? -s : s;
}

static void send_axis(void *cls, int axis, float v) {
  if (v == s_prev_axis[axis]) return;
  s_prev_axis[axis] = v;
  if (e_joyaxis) e_joyaxis(fake_env, cls, 0, axis, v);
}

static void poll_input(void) {
  void *cls = jni_activity_class();
  padUpdate(&pad);
  const u64 cur = padGetButtons(&pad);
  const unsigned NB = sizeof(s_btnmap) / sizeof(*s_btnmap);

  if (e_joybutton) {
    // Release any synthetic press from the previous poll FIRST, so a real press
    // this frame can't collide with a lingering synthetic hold.
    if (s_synth_held) {
      for (unsigned i = 0; i < NB; i++)
        if (s_synth_held & s_btnmap[i].sw)
          e_joybutton(fake_env, cls, 0, s_btnmap[i].btn, 0);
      s_synth_held = 0;
    }
    // Presses the capture thread saw while this poll was blocked inside e_step.
    const u64 pend = __atomic_exchange_n(&s_pending_down, 0, __ATOMIC_RELAXED);
    for (unsigned i = 0; i < NB; i++) {
      const u64 m = s_btnmap[i].sw;
      if ((cur & m) && !(s_prev_buttons & m))      e_joybutton(fake_env, cls, 0, s_btnmap[i].btn, 1);
      else if (!(cur & m) && (s_prev_buttons & m)) e_joybutton(fake_env, cls, 0, s_btnmap[i].btn, 0);
      else if ((pend & m) && !(cur & m)) { // tapped during a stall, already released
        e_joybutton(fake_env, cls, 0, s_btnmap[i].btn, 1); // press now
        s_synth_held |= m;                                 // release next poll (never coalesced)
      }
    }
  }

  // sticks: godot's android convention is Y-down-positive
  HidAnalogStickState l = padGetStickPos(&pad, 0);
  HidAnalogStickState r = padGetStickPos(&pad, 1);
  send_axis(cls, GD_AXIS_LX, stick_norm(l.x));
  send_axis(cls, GD_AXIS_LY, -stick_norm(l.y));
  send_axis(cls, GD_AXIS_RX, stick_norm(r.x));
  send_axis(cls, GD_AXIS_RY, -stick_norm(r.y));
  // ZL/ZR as digital triggers
  send_axis(cls, GD_AXIS_LT, (cur & HidNpadButton_ZL) ? 1.0f : 0.0f);
  send_axis(cls, GD_AXIS_RT, (cur & HidNpadButton_ZR) ? 1.0f : 0.0f);

  s_prev_buttons = cur;

  // Single-finger touchscreen. Godot Android expects 6 floats per pointer:
  // id, x, y, pressure, tilt_x, tilt_y.
// Touchscreen -> Godot Android touch events.
// libnx supports up to 16 simultaneous fingers.
// Godot expects 6 floats per pointer:
// id, x, y, pressure, tilt_x, tilt_y.
if (e_dispatchTouchEvent) {
  HidTouchScreenState ts = {0};

  const int have =
    hidGetTouchScreenStates(&ts, 1) && ts.count > 0;

  /*
   * Previous frame's active fingers.
   * We keep the full state because ACTION_POINTER_UP must
   * identify a finger which may already be absent from the
   * current Switch touch sample.
   */
  static HidTouchState prev_touches[16];
  static int prev_count = 0;

  /*
   * Convert one Switch touch into Godot's 6-float format.
   */
  float pos[16 * 6];

  /*
   * First touch of a gesture.
   */
  if (prev_count == 0 && have) {
    for (int i = 0; i < ts.count; i++) {
      pos[i * 6 + 0] = (float)ts.touches[i].finger_id;
      pos[i * 6 + 1] =
        (float)ts.touches[i].x *
        screen_width / 1280.0f;
      pos[i * 6 + 2] =
        (float)ts.touches[i].y *
        screen_height / 720.0f;
      pos[i * 6 + 3] = 1.0f;
      pos[i * 6 + 4] = 0.0f;
      pos[i * 6 + 5] = 0.0f;
    }

    void *arr =
      jni_new_float_array(ts.count * 6, pos);

    e_dispatchTouchEvent(
      fake_env,
      cls,
      0,                  /* ACTION_DOWN */
      (int)ts.touches[0].finger_id,
      ts.count,
      arr,
      0
    );

    jni_release_local(arr);
  }

  /*
   * Fingers were already active.
   * First detect removed fingers.
   */
  if (prev_count > 0) {
    for (int p = 0; p < prev_count; p++) {
      const u32 old_id =
        prev_touches[p].finger_id;

      int still_present = 0;

      if (have) {
        for (int i = 0; i < ts.count; i++) {
          if (ts.touches[i].finger_id == old_id) {
            still_present = 1;
            break;
          }
        }
      }

      if (!still_present) {
        /*
         * Last finger -> ACTION_UP.
         * More than one finger -> ACTION_POINTER_UP.
         */
        const int last_removed =
          (prev_count == 1);

        const int action =
          last_removed ? 1 : 6;

        /*
         * For POINTER_UP Godot wants the pointer id
         * of the released finger. For ACTION_UP it ignores
         * the pointer argument.
         */
        const int pointer =
          (int)old_id;

        /*
         * Android/Godot's touch handler only needs the released
         * pointer for POINTER_UP, but sending the previous full
         * set is safest because it preserves its old position.
         */
        int count_for_event = prev_count;

        for (int i = 0; i < prev_count; i++) {
          pos[i * 6 + 0] =
            (float)prev_touches[i].finger_id;

          pos[i * 6 + 1] =
            (float)prev_touches[i].x *
            screen_width / 1280.0f;

          pos[i * 6 + 2] =
            (float)prev_touches[i].y *
            screen_height / 720.0f;

          pos[i * 6 + 3] = 1.0f;
          pos[i * 6 + 4] = 0.0f;
          pos[i * 6 + 5] = 0.0f;
        }

        void *arr =
          jni_new_float_array(
            count_for_event * 6,
            pos
          );

        e_dispatchTouchEvent(
          fake_env,
          cls,
          action,
          pointer,
          count_for_event,
          arr,
          0
        );

        jni_release_local(arr);
      }
    }
  }

  /*
   * Detect newly added fingers.
   */
  if (have) {
    for (int n = 0; n < ts.count; n++) {
      const u32 new_id =
        ts.touches[n].finger_id;

      int was_present = 0;

      for (int p = 0; p < prev_count; p++) {
        if (prev_touches[p].finger_id == new_id) {
          was_present = 1;
          break;
        }
      }

      if (!was_present) {
        /*
         * If there was no previous finger this was already handled
         * by ACTION_DOWN. Otherwise this is a new pointer.
         */
        if (prev_count > 0) {
          for (int i = 0; i < ts.count; i++) {
            pos[i * 6 + 0] =
              (float)ts.touches[i].finger_id;

            pos[i * 6 + 1] =
              (float)ts.touches[i].x *
              screen_width / 1280.0f;

            pos[i * 6 + 2] =
              (float)ts.touches[i].y *
              screen_height / 720.0f;

            pos[i * 6 + 3] = 1.0f;
            pos[i * 6 + 4] = 0.0f;
            pos[i * 6 + 5] = 0.0f;
          }

          void *arr =
            jni_new_float_array(
              ts.count * 6,
              pos
            );

          e_dispatchTouchEvent(
            fake_env,
            cls,
            5,              /* ACTION_POINTER_DOWN */
            (int)new_id,
            ts.count,
            arr,
            0
          );

          jni_release_local(arr);
        }
      }
    }

    /*
     * MOVE for every active finger.
     */
    if (prev_count > 0) {
      for (int i = 0; i < ts.count; i++) {
        pos[i * 6 + 0] =
          (float)ts.touches[i].finger_id;

        pos[i * 6 + 1] =
          (float)ts.touches[i].x *
          screen_width / 1280.0f;

        pos[i * 6 + 2] =
          (float)ts.touches[i].y *
          screen_height / 720.0f;

        pos[i * 6 + 3] = 1.0f;
        pos[i * 6 + 4] = 0.0f;
        pos[i * 6 + 5] = 0.0f;
      }

      void *arr =
        jni_new_float_array(
          ts.count * 6,
          pos
        );

      e_dispatchTouchEvent(
        fake_env,
        cls,
        2,                /* ACTION_MOVE */
        0,
        ts.count,
        arr,
        0
      );

      jni_release_local(arr);
    }
  }

  /*
   * Save current state for the next frame.
   */
  if (have) {
    prev_count = ts.count;

    for (int i = 0; i < ts.count; i++)
      prev_touches[i] = ts.touches[i];
  } else {
    prev_count = 0;
  }
}
}

// ---------------------------------------------------------------------------
// game thread (owns the EGL context and the whole GodotLib lifecycle)
// ---------------------------------------------------------------------------

static Thread s_game_thread;
static volatile int s_game_running = 1;
static volatile int s_frames_done = 0; // step() iterations completed (watchdog)

// ---------------------------------------------------------------------------
// CPU boost for loads. Two ways in:
// - the game announces its loads: it prints "[nx] boost 1" and "[nx] boost 0"
//   (only on the Switch; godot_shim.c watches the engine log for them). A
//   forgotten "boost 0" ends after GAME_BOOST_MAX_NS;
// - a frame that is slow AND opens many assets: a load nobody announced. It
//   ends after NX_BOOST_TAIL_FRAMES calm frames. Once the game spoke, only if
//   the boost costs the GPU nothing (see below).
// The rule itself is nx_boost_rule_step (nx_tune.c), also for the boot.
// How (config load_boost): 2 (default) = only the CPU to 1785 MHz through the
// clock service, the GPU keeps its clock (nx_clock_boost; FastLoad if that
// fails); 1 = FastLoad: CPU 1785 MHz, but the GPU drops to 76.8 MHz; 0 = no
// boost, only the markers. Every change is logged as "[boost] on|off @frame N (why)".
// ---------------------------------------------------------------------------
// [M] The tail was 15: on 19-10 every load was followed by 15-16 GPU-bound frames
// of 149-183 ms (the GPU on FastLoad's 76.8 MHz), also the first frames of a stage.
#define GAME_BOOST_MAX_NS 60000000000ULL
static volatile int s_boosted = 1;         // main() starts boosted for the boot
static volatile int s_fastload = 1;        // the boost is FastLoad (apm), not the CPU-only one
static volatile int s_boost_ended = 0;     // a boost ended: the step loop starts a new phase of stall lines
static volatile int s_game_boost = 0;      // the game announced a load ("[nx] boost 1")
static volatile u64 s_game_boost_tick = 0; // when it did
static volatile int s_game_said_off = 0;   // the game said "[nx] boost 0" (the step loop clears it)
static volatile int s_game_spoke = 0;      // the game printed an "[nx] boost" line this session

// Two threads can switch: the step loop, and the thread that printed the game's
// "[nx] boost 0/1". With config render_thread 1 that may be Godot's render thread
// (stage.gd prints "boost 0" from frame_post_draw) while the step loop switches
// too. So the flag flips with one atomic exchange (only one caller sees the
// change), and a small spinlock keeps the flag and the FastLoad mode in the same
// order: the mode on the hardware is always the one of the last flag. A spinlock
// like the log's (util.c), not a libnx Mutex; nobody holds it for long.
static volatile int s_boost_lock = 0;

static void boost_set(int on, const char *why) {
  for (int i = 0; __atomic_exchange_n(&s_boost_lock, 1, __ATOMIC_ACQUIRE); i += i < 16)
    svcSleepThread(i < 16 ? 0 : 50000);
  const int was = __atomic_exchange_n(&s_boosted, on, __ATOMIC_ACQ_REL);
  const char *how = "";
  if (was != on && on) {
    // With config cpu_clock >= 1785 the CPU already runs at FastLoad's rate, and
    // FastLoad would only take the GPU down to 76.8 MHz: then a boost is only a
    // phase marker. load_boost 2: only the CPU (nx_tune.c); FastLoad when that
    // is not possible.
    if (nx_clock_covers_fastload()) {
      how = " -- no FastLoad: cpu_clock is already as high";
    } else if (config.load_boost == 0) {
      how = " -- only a marker: load_boost 0";
    } else if (config.load_boost == 2 && nx_clock_boost(1, s_focused)) {
      how = " (CPU 1785 MHz, the GPU keeps its clock)";
    } else {
      cpu_boost(1);
      __atomic_store_n(&s_fastload, 1, __ATOMIC_RELEASE);
      how = " (FastLoad: the GPU on 76.8 MHz)";
    }
  } else if (was != on) {
    // The CPU-only boost undoes itself (our rate or the stock one back; not behind
    // HOME: there main() gave the system its stock rate). Else boost off = apm's
    // Normal mode, which resets the CPU clock: put cpu_clock back (nx_tune.c;
    // no-op when it is off), but not behind HOME either.
    if (!nx_clock_boost(0, s_focused)) {
      cpu_boost(0);
      __atomic_store_n(&s_fastload, 0, __ATOMIC_RELEASE);
      if (s_focused) nx_clock_apply();
    }
    __atomic_store_n(&s_boost_ended, 1, __ATOMIC_RELEASE);
  }
  __atomic_store_n(&s_boost_lock, 0, __ATOMIC_RELEASE);
  if (was == on) return;
  debugPrintf("[boost] %s @frame %d (%s)%s\n", on ? "on" : "off", s_frames_done, why, how);
}

// "[nx] boost 1" / "[nx] boost 0" from the game (godot_shim.c). Runs on the thread
// that printed it, inside a step, so it takes effect at once (the stage load is
// one step of ~30 s). With render_thread 1 that may be the render thread (see
// boost_set).
void nx_game_boost(int on) {
  __atomic_store_n(&s_game_boost_tick, armGetSystemTick(), __ATOMIC_RELAXED);
  __atomic_store_n(&s_game_boost, on, __ATOMIC_RELEASE);
  __atomic_store_n(&s_game_spoke, 1, __ATOMIC_RELEASE);
  if (!on) __atomic_store_n(&s_game_said_off, 1, __ATOMIC_RELEASE);
  if (on == __atomic_load_n(&s_boosted, __ATOMIC_ACQUIRE))
    debugPrintf("[boost] %s @frame %d (game; it already was)\n", on ? "on" : "off", s_frames_done);
  else if (!on)
    boost_set(0, "game");
  else if (s_focused) // never behind HOME; the step loop turns it on when focus is back
    boost_set(1, "game");
}

// libnx (applet.c): 1 makes the exit path end the application through
// ISelfController::Exit instead of returning to hbloader. Set only when the
// system asked us to close (HOME > Close, power off); a quit from the game
// itself still returns to the homebrew menu.
u32 __nx_applet_exit_mode = 0;

// ---------------------------------------------------------------------------
// debug telemetry (DEBUG_LOG only): boot phase timings + gameplay stalls,
// written to <data_root>/boot_stats.txt when DEBUG_LOG is on (see stats_open)
// ---------------------------------------------------------------------------

static u64 s_t_boot;
static FILE *s_stats;

static void stats_open(void) {
#if DEBUG_LOG
  char p[300];
  snprintf(p, sizeof(p), "%s/boot_stats.txt", config.save_root);
  keep_old_copies(p, LOG_KEEP); // the run before -> boot_stats.1.txt (log_keep.c, up to .5)
  s_stats = fopen(p, "w");
  s_t_boot = armGetSystemTick();
  if (s_stats) {
    fprintf(s_stats, "build " __DATE__ " " __TIME__ "\n");
    fflush(s_stats);
  }
#endif
}

static void stats_mark(const char *what) {
  if (!s_stats) return;
  const u64 ms = armTicksToNs(armGetSystemTick() - s_t_boot) / 1000000ull;
  fprintf(s_stats, "%7llu ms  %s\n", (unsigned long long)ms, what);
  fflush(s_stats);
}

// Prefix of the engine log lines (godot_log_line): the clock of boot_stats.txt and
// the frame number of the "[perf] stall ... @frame N" lines (the frame being stepped).
unsigned long long nx_boot_ms(void) {
  return s_t_boot ? (unsigned long long)(armTicksToNs(armGetSystemTick() - s_t_boot) / 1000000ull) : 0ull;
}
int nx_frame_index(void) { return s_frames_done; }

static void game_thread_fn(void *arg) {
  (void)arg;
  tls_setup_guard(); // bionic stack canary from tpidr_el0+0x28
  nx_thread_begin(NX_THREAD_GAME, "game thread (GodotLib.step)");

  eglMakeCurrent(s_dpy, s_surf, s_surf, s_ctx);
  eglSwapInterval(s_dpy, 1); // EGL path only; the game renders through Vulkan,
                             // which presents FIFO (the only mode NVK exposes on
                             // Switch), so the framerate is bounded by the render
                             // resolution, not by any vsync toggle.

  void *cls = jni_activity_class();

  if (e_JNI_OnLoad) {
    debugPrintf(">> JNI_OnLoad...\n");
    e_JNI_OnLoad(fake_vm, NULL);
    debugPrintf(">> JNI_OnLoad ok\n");
  }

  debugPrintf(">> GodotLib.initialize...\n");
  jboolean ok;
  if (s_glue_44)
    ok = e_initialize44(fake_env, cls, jni_activity_object(),
                        jni_godot_object(), jni_assetmgr_object(),
                        jni_godot_io_object(), jni_netutils_object(),
                        jni_dirhandler_object(), jni_filehandler_object(),
                        0 /* use_apk_expansion */);
  else
    ok = e_initialize(fake_env, cls,
                      jni_godot_object(), jni_assetmgr_object(),
                      jni_godot_io_object(), jni_netutils_object(),
                      jni_dirhandler_object(), jni_filehandler_object(),
                      0 /* use_apk_expansion */);
  debugPrintf(">> GodotLib.initialize -> %d\n", (int)ok);
  if (!ok) fatal_error("GodotLib.initialize failed.");
  stats_mark("GodotLib.initialize");

  // force the GL compatibility renderer; redundant with the project settings
  // but immune to project.binary quirks. When <data_root>/game.pck exists
  // (tools/make_pck.py), mount it as the main pack: offset reads from one
  // file instead of per-file SD path walks (much faster boot/level loads).
  static char pck_path[300];
  snprintf(pck_path, sizeof(pck_path), "%s/game.pck", config.data_root);
  struct stat pck_st;
  // Official 4.7 templates are built with disable_path_overrides and ABORT on
  // --main-pack. Megabonk's game.pck is found by the engine itself instead: on
  // Android ProjectSettings tries "<exec_path>.pck" with exec_path "apk", and
  // resolve_gd_path() (jni_fake.c) maps "apk.pck" to <data_root>/game.pck.
  const int pck_present = (stat(pck_path, &pck_st) == 0);
  const int have_pck = 0;
  debugPrintf(">> game pack: %s (%s)\n", pck_path, pck_present ? "found, served as apk.pck" : "absent, using assets/");
  stats_mark(pck_present ? "game pack: FOUND (game.pck as apk.pck)" : "game pack: ABSENT (assets/ dir)");

  const char *args[12];
  int nargs = 0;
  if (s_use_vulkan) {
    // "mobile" (SceneForwardMobile), NOT forward_plus: forward_plus compiles the
    // whole desktop 3D pipeline up front (dozens of shader sets a 2D game never
    // uses) -- minutes of compile = black screen. mobile drops all of it and still
    // gets Godot's Vulkan RD pipeline cache. Override via config.txt if needed.
    args[nargs++] = "--rendering-method";
    args[nargs++] = config.rendering_method[0] ? config.rendering_method : "mobile";
    args[nargs++] = "--rendering-driver";
    args[nargs++] = "vulkan";
    // NOTE: no --render-thread pin. We used to force "safe" (render on the main
    // thread) because the engine's separate render thread had no bionic stack
    // guard and faulted. Now EVERY thread gets the guard (pthread trampoline +
    // --wrap=pthread_create for Mesa), so multi-threaded rendering is safe again
    // -- and necessary: with rendering pinned to the main thread, a resource load
    // that needs GPU work (shader compile / texture upload) deadlocks, because
    // the main thread is blocked waiting on that very load.
  } else {
    args[nargs++] = "--rendering-method";
    args[nargs++] = "gl_compatibility";
    args[nargs++] = "--rendering-driver";
    args[nargs++] = "opengl3";
  }
  if (have_pck) {
    args[nargs++] = "--main-pack";
    args[nargs++] = pck_path;
  }
  // NOTE: passing --verbose makes Godot install a *synchronous* GL debug
  // callback. On Galaxy on Fire that fires 54+ times/frame (the text_style.gdshader
  // sampler binding the old nouveau driver rejects), which alone tanks the
  // framerate and floods the SD log. Keep it OFF by default even when
  // DEBUG_LOG is on -- our own [wrapper]/[patch]/[audio] logs and the crash
  // handler still work; we just don't ask the engine for its verbose+GL-debug
  // firehose. Flip GODOT_VERBOSE to 1 only to debug engine-side load issues.
#ifndef GODOT_VERBOSE
#define GODOT_VERBOSE 0
#endif
#if GODOT_VERBOSE
  args[nargs++] = "--verbose";
#endif
  // Disable Android frame pacing (Swappy) through our writable _ovr file.
  // The actual game payload is read-only in ROMFS, so never write override.cfg
  // into romfs:/assets.
  if (s_use_vulkan)
    write_frame_pacing_override();

  void *cmdline = jni_new_string_array(nargs, args);

  debugPrintf(">> GodotLib.setup...\n");
  ok = e_setup(fake_env, cls, cmdline, jni_tts_object());
  debugPrintf(">> GodotLib.setup -> %d\n", (int)ok);
  if (!ok) fatal_error("GodotLib.setup (Main::setup) failed.\nCheck %s.", LOG_NAME);
  stats_mark("GodotLib.setup (project+drivers)");

  debugPrintf(">> newcontext/resize (%dx%d)...\n", screen_width, screen_height);
  e_newcontext(fake_env, cls, jni_surface_object());
  e_resize(fake_env, cls, NULL, screen_width, screen_height);

  debugPrintf(">> entering step loop\n");
  int frames = 0;
  int paused = 0;
  int announced_pad = 0;
  // CPU boost for loads: see boost_set and nx_boost_rule_step. main() started it
  // for the boot; the rule keeps it until the boot's big step has run.
  NxBoostRule boost_rule;
  nx_boost_rule_init(&boost_rule);
  int last_opens = 0; // asset-open count last frame, to detect genuine load stalls
  // asset io of the last frame, for the stall lines (counters in godot_shim.c)
  int last_misses = 0, last_ram = 0;
  u64 last_open_ticks = 0, last_read_ticks = 0;
  // Stall lines in the debug log: at most STALL_LINES_PER_PHASE per phase (the
  // count restarts when a load boost ends) and STALL_LINES_MAX per session. [M] With
  // one cap of 80 the 19-10 log ran out at the stage load (frame 1180): no line from
  // the run itself. Every 600 frames a summary line counts the rest.
  #define STALL_LINES_PER_PHASE 80
  #define STALL_LINES_MAX 2000
  int stall_lines = 0, stall_lines_total = 0;
  int win_stalls = 0, win_worst_frame = -1; // stalls > 80 ms since the last summary line
  u64 win_worst_ms = 0;
  // Steady-state framerate window: every FPS_WIN gameplay frames, summarize the
  // real frametime (avg/worst) and how many missed 60/30 fps. Frames over 100 ms
  // are the big one-off load stalls (logged separately above) and are excluded so
  // this reflects actual in-game smoothness, not boot/scene loads.
  #define FPS_WIN 120
  u64 fps_sum_ns = 0, fps_work_ns = 0, fps_worst_ns = 0;
  int fps_n = 0, fps_miss60 = 0, fps_miss30 = 0;

  while (s_game_running && !jni_quit_requested) {
    // HOME menu, sleep or a system applet: stop stepping, so no new GPU work is
    // submitted until we are back in focus (the process keeps running with
    // AppletFocusHandlingMode_NoSuspend, see main()). Checked between steps only;
    // a step that is already running finishes first.
    if (!s_focused) {
      if (!paused) {
        if (e_focusout) e_focusout(fake_env, cls);           // pauses the game's audio
        // render_thread 1: Godot's own render thread may still be drawing the last frame, while
        // onRendererPaused runs RenderingDevice::update_pipeline_cache on THIS thread (the RD is not
        // thread-safe) [A]. No new frame comes (the loop no longer steps): ~2 frames of waiting let
        // the render thread finish first.
        if (config.render_thread == 1) svcSleepThread(80 * 1000 * 1000);
        if (e_onRendererPaused) e_onRendererPaused(fake_env, cls);
        boost_set(0, "HOME");                                // stock clocks for the system
        paused = 1;
        debugPrintf(">> paused (out of focus) after %d frames%s\n", frames,
                    config.render_thread == 1 ? " (render thread: 80 ms wait first)" : "");
        debugFlush(); // the user may power off from here
      }
      svcSleepThread(16 * 1000 * 1000);
      continue;
    }
    if (paused) {
      debugPrintf(">> resumed (in focus)\n");
      if (e_onRendererResumed) e_onRendererResumed(fake_env, cls);
      if (e_focusin) e_focusin(fake_env, cls);
      paused = 0;
    }

    if (announced_pad) poll_input();

    if (frames < 8) debugPrintf(">> step %d begin\n", frames + 1);
    const u64 t0 = armGetSystemTick();
    e_step(fake_env, cls);
    if (frames < 8) debugPrintf(">> step %d done\n", frames + 1);
    const u64 t_work = armGetSystemTick(); // after game logic + GPU command submit
    if (!s_use_vulkan && s_dpy != EGL_NO_DISPLAY && s_surf != EGL_NO_SURFACE)
      eglSwapBuffers(s_dpy, s_surf);
    const u64 t_end = armGetSystemTick();  // after present (GPU wait + vblank)
    const u64 work_ns = armTicksToNs(t_work - t0);
    const u64 step_ns = armTicksToNs(t_end - t0);
    const u64 step_ms = step_ns / 1000000ull;

    // Only FastLoad on a genuine big load stall (the boot into a scene, or a
    // level transition): a frame that is very slow AND opens a large batch of
    // assets. A GPU-bound gameplay frame is slow too but opens few/no assets, and
    // FastLoad would drop its GPU to 76.8 MHz -- which on hardware showed the GPU
    // flickering 307<->76.8 mid-play and stuttering. Requiring both a >100 ms
    // frame and >100 new asset opens keeps gameplay on the full GPU clock.
    const int opens_delta = g_asset_open_count - last_opens;
    last_opens = g_asset_open_count;
    const int misses_now = __atomic_load_n(&g_asset_miss_count, __ATOMIC_RELAXED);
    const u64 open_ticks_now = __atomic_load_n(&g_asset_open_ticks, __ATOMIC_RELAXED);
    const u64 read_ticks_now = __atomic_load_n(&g_asset_read_ticks, __ATOMIC_RELAXED);
    const int ram_now = __atomic_load_n(&g_asset_ram_count, __ATOMIC_RELAXED);
    const int misses_delta = misses_now - last_misses;
    const int ram_delta = ram_now - last_ram;
    const u64 open_ms = armTicksToNs(open_ticks_now - last_open_ticks) / 1000000ull;
    const u64 read_ms = armTicksToNs(read_ticks_now - last_read_ticks) / 1000000ull;
    last_misses = misses_now;
    last_ram = ram_now;
    last_open_ticks = open_ticks_now;
    last_read_ticks = read_ticks_now;
    int game_boost = __atomic_load_n(&s_game_boost, __ATOMIC_ACQUIRE);
    if (game_boost &&
        armTicksToNs(armGetSystemTick() - __atomic_load_n(&s_game_boost_tick, __ATOMIC_RELAXED)) >= GAME_BOOST_MAX_NS) {
      game_boost = 0; // safety net: the game never said "[nx] boost 0"
      __atomic_store_n(&s_game_boost, 0, __ATOMIC_RELEASE);
      debugPrintf("[boost] the game's boost ran %llu s without \"boost 0\"; ending it\n",
                  GAME_BOOST_MAX_NS / 1000000000ULL);
    }
    // the step in which the game said "[nx] boost 0" is not a new load (nx_tune.c)
    const int game_said_off = __atomic_exchange_n(&s_game_said_off, 0, __ATOMIC_ACQ_REL);
    // the game speaks for itself; a boost now would be FastLoad (GPU 76.8 MHz)
    boost_rule.game_spoke = __atomic_load_n(&s_game_spoke, __ATOMIC_ACQUIRE);
    boost_rule.boost_slows_gpu = !nx_clock_covers_fastload() &&
      (config.load_boost == 1 || (config.load_boost == 2 && !nx_clock_boost_usable()));
    switch (nx_boost_rule_step(&boost_rule, __atomic_load_n(&s_boosted, __ATOMIC_ACQUIRE), game_boost,
                               game_said_off, step_ms, opens_delta)) {
    case NX_BOOST_ON_GAME: // an announced load: the boost until the game's "[nx] boost 0"
      if (s_focused) boost_set(1, "game, focus back");
      break;
    case NX_BOOST_ON_LOAD: // genuine big load stall: burst CPU (FastLoad only before the game spoke)
      if (s_focused) boost_set(1, "load"); // never boost behind HOME
      break;
    case NX_BOOST_OFF_CALM:
      // past the last big load -> back to stock so the GPU runs at its full
      // 307/384/768 MHz for rendering instead of FastLoad's 76.8 MHz.
      boost_set(0, "calm");
      break;
    default:
      break;
    }
    if (__atomic_exchange_n(&s_boost_ended, 0, __ATOMIC_ACQ_REL)) stall_lines = 0; // load over: a new phase of stall lines

    if (step_ms > 50) { // log notable slow frames (load or GPU-bound), capped
      if (step_ms > 100 && announced_pad && s_stats && frames < 100000) {
        // buffered: flushed with the [perf] line every 600 frames and on exit
        fprintf(s_stats, "stall %4llu ms  frame %d\n", (unsigned long long)step_ms, frames);
      }
      // Record notable stalls in the debug log (capped) with the running asset-
      // open counts, to see where load time goes and whether resources are being
      // re-opened (opens climbing during a stall = re-loading, not I/O volume).
      // "io": this frame's asset opens (how many from the pack's RAM cache),
      // failed opens (misses: probes for files that do not exist, x.remap and
      // the like) and the time spent inside AAssetManager_open and AAsset_read.
      if (step_ms > 80) {
        win_stalls++;
        if (step_ms > win_worst_ms) { win_worst_ms = step_ms; win_worst_frame = frames; }
        if (stall_lines < STALL_LINES_PER_PHASE && stall_lines_total < STALL_LINES_MAX) {
          debugPrintf("[perf] stall %llu ms @frame %d (asset opens=%d, from pack=%d) "
                      "io +%d opens (%d ram), %d miss, open %llu ms, read %llu ms\n",
                      (unsigned long long)step_ms, frames, g_asset_open_count, g_asset_pack_open_count,
                      opens_delta, ram_delta, misses_delta, (unsigned long long)open_ms,
                      (unsigned long long)read_ms);
          stall_lines++;
          stall_lines_total++;
          if (stall_lines == STALL_LINES_PER_PHASE)
            debugPrintf("[perf] %d stall lines in this phase; the rest only in the 600-frame summary\n",
                        STALL_LINES_PER_PHASE);
        }
      }
    }


    frames++;
    s_frames_done = frames;
    if ((frames % 600) == 0) {
      debugPrintf("[perf] frame %d: asset opens=%d (from pack=%d, ram=%d, %zu KB), misses=%d, io open %llu ms, "
                  "read %llu ms; %d stalls > 80 ms since the last line (worst %llu ms @frame %d)\n",
                  frames, g_asset_open_count, g_asset_pack_open_count, ram_now, asset_pack_cache_used() / 1024,
                  misses_now,
                  (unsigned long long)(armTicksToNs(open_ticks_now) / 1000000ull),
                  (unsigned long long)(armTicksToNs(read_ticks_now) / 1000000ull),
                  win_stalls, (unsigned long long)win_worst_ms, win_worst_frame);
      win_stalls = 0; win_worst_ms = 0; win_worst_frame = -1;
      if (s_stats) fflush(s_stats);
    }

    // Steady-state framerate: only count real gameplay frames (<=100 ms); the big
    // load stalls are excluded so this shows in-game smoothness, not scene loads.
    if (step_ms <= 100) {
      fps_sum_ns += step_ns;
      fps_work_ns += work_ns;
      if (step_ns > fps_worst_ns) fps_worst_ns = step_ns;
      if (step_ns > 16666667ull) fps_miss60++; // slower than 1/60 s
      if (step_ns > 33333333ull) fps_miss30++; // slower than 1/30 s
      if (++fps_n >= FPS_WIN) {
        const u64 avg_ns = fps_sum_ns / (u64)fps_n;
        const u64 avg_work = fps_work_ns / (u64)fps_n;
        const u64 avg_swap = avg_ns > avg_work ? avg_ns - avg_work : 0;
        debugPrintf("[fps] %d frames: avg %llu.%02llu ms (%llu fps) = work %llu.%02llu + "
                    "swap %llu.%02llu, worst %llu ms, missed60 %d, missed30 %d\n",
                    fps_n,
                    (unsigned long long)(avg_ns / 1000000ull),
                    (unsigned long long)((avg_ns / 10000ull) % 100ull),
                    (unsigned long long)(avg_ns ? 1000000000ull / avg_ns : 0),
                    (unsigned long long)(avg_work / 1000000ull),
                    (unsigned long long)((avg_work / 10000ull) % 100ull),
                    (unsigned long long)(avg_swap / 1000000ull),
                    (unsigned long long)((avg_swap / 10000ull) % 100ull),
                    (unsigned long long)(fps_worst_ns / 1000000ull),
                    fps_miss60, fps_miss30);
        fps_sum_ns = 0; fps_work_ns = 0; fps_worst_ns = 0; fps_n = 0; fps_miss60 = 0; fps_miss30 = 0;
      }
    }
    if (frames == 1) stats_mark("step 1 (engine servers up)");
    if (frames == 4) stats_mark("step 4 (game scene running)");
    if (!announced_pad && frames >= 4) {
      // engine servers are up after the first steps; announce the pad once
      if (e_joyconnectionchanged) {
        void *name = jni_new_string("Nintendo Switch Controller");
        e_joyconnectionchanged(fake_env, cls, 0, 1, name);
        jni_release_local(name);
      }
      announced_pad = 1;
      debugPrintf(">> pad announced after %d frames\n", frames);
    }
  }

  debugPrintf(">> leaving step loop (running=%d quit=%d)\n", s_game_running, jni_quit_requested);
  debugFlush();
  // Godot's own shutdown (Main::cleanup): frees the scene tree, which is where
  // the game writes its save files. On a system close request main() waits for
  // this only up to EXIT_WAIT_NS.
  if (e_ondestroy && !jni_quit_requested)
    e_ondestroy(fake_env, cls);
  if (s_stats) fflush(s_stats);
  debugPrintf(">> engine shut down\n");
  s_game_running = 0;
}

// ---------------------------------------------------------------------------
// hang watchdog: when the game thread stops completing steps, pause it and
// dump PC/LR plus an FP-chain backtrace so the stall site lands in the log.
// Offsets are printed relative to both loaded modules and the wrapper.
// ---------------------------------------------------------------------------

int main(void); // forward-declared: the watchdog uses it as a code anchor

static void log_code_addr(const char *tag, uint64_t a) {
  // anchor the wrapper's code region on a known function (module base symbols
  // resolve to 0 under hbl); offsets are then relative to main()
  const uint64_t wrap_base = ((uint64_t)&main) & ~0xFFFFFull;
  const uint64_t gd_base = (uint64_t)game_mod.load_virtbase;
  const uint64_t cxx_base = (uint64_t)cxx_mod.load_virtbase;
  if (a >= gd_base && a < gd_base + game_mod.load_size)
    debugPrintf("[watchdog]   %s %016llx  godot+0x%llx\n", tag, (unsigned long long)a, (unsigned long long)(a - gd_base));
  else if (a >= cxx_base && a < cxx_base + cxx_mod.load_size)
    debugPrintf("[watchdog]   %s %016llx  libc+++0x%llx\n", tag, (unsigned long long)a, (unsigned long long)(a - cxx_base));
  else if (a >= wrap_base && a < wrap_base + 0x800000)
    debugPrintf("[watchdog]   %s %016llx  megabonk+0x%llx\n", tag, (unsigned long long)a, (unsigned long long)(a - wrap_base));
  else
    debugPrintf("[watchdog]   %s %016llx\n", tag, (unsigned long long)a);
}

static void watchdog_dump_thread(Thread *t, const char *what) {
  if (R_FAILED(threadPause(t))) {
    debugPrintf("[watchdog] could not pause %s\n", what);
    return;
  }
  ThreadContext ctx;
  Result rc = svcGetThreadContext3(&ctx, t->handle);
  if (R_SUCCEEDED(rc)) {
    debugPrintf("[watchdog] %s:\n", what);
    log_code_addr("PC", ctx.pc.x);
    log_code_addr("LR", ctx.lr);
    // walk the frame-pointer chain: [fp] = next fp, [fp+8] = return address
    uint64_t fp = ctx.fp;
    const uint64_t sp = ctx.sp;
    for (int i = 0; i < 12; i++) {
      if (fp < sp || fp > sp + (16ull << 20) || (fp & 7)) break;
      const uint64_t next = *(const uint64_t *)fp;
      const uint64_t ret = *(const uint64_t *)(fp + 8);
      if (!ret) break;
      char tag[8];
      snprintf(tag, sizeof(tag), "#%d", i);
      log_code_addr(tag, ret);
      if (next <= fp) break;
      fp = next;
    }
  } else {
    debugPrintf("[watchdog] svcGetThreadContext3(%s) failed: %08x\n", what, rc);
  }
  threadResume(t);
}

static void watchdog_dump(void) {
  debugPrintf("[watchdog] bases: main()=%p godot=%p libc++=%p\n",
              (void *)&main, game_mod.load_virtbase, cxx_mod.load_virtbase);
  watchdog_dump_thread(&s_game_thread, "game thread");

  Thread *thr[16];
  void *entry[16];
  int n = megabonk_engine_threads(thr, entry, 16);
  for (int i = 0; i < n; i++) {
    char what[64];
    snprintf(what, sizeof(what), "engine thread %d (entry godot+0x%lx)", i,
             (unsigned long)((uintptr_t)entry[i] - (uintptr_t)game_mod.load_virtbase));
    watchdog_dump_thread(thr[i], what);
  }
}

static void load_module(so_module *mod, const char *path, void *base, size_t limit) {
  int res = so_load(mod, path, base, limit);
  if (res < 0)
    fatal_error("Could not load\n%s (%d).", path, res);

  // Keep the module identity Android-compatible even when the backing file is
  // addressed through the NRO ROMFS device prefix. dlpi_name is exposed to the
  // engine by dl_iterate_phdr and must remain a bare soname, not "romfs:/...".
  const char *slash = strrchr(path, '/');
  const char *name = slash ? slash + 1 : path;
  strlcpy(mod->name, name, sizeof(mod->name));

  debugPrintf("== so_load %s ok (load_size=%u KB) ==\n", name, (unsigned)(mod->load_size >> 10));
}

static int ui_mode_mobile(void) {
  return strcmp(config.ui_mode, "mobile") == 0;
}

__attribute__((unused)) static void sync_ui_mode_setting(void) {
  /*
   * The game initializes settings.touch from OS.has_feature("mobile") and then
   * restores user://settings.cfg. config.txt's ui_mode is authoritative:
   * "mobile" enables the mobile touch UI, while "desktop" disables it.
   *
   * Preserve all other settings and replace only [options]/touch.
   */
  const int mobile = ui_mode_mobile();
  char path[512];
  snprintf(path, sizeof(path), "%s/settings.cfg", config.save_root);

  FILE *in = fopen(path, "r");
  if (!in) {
    FILE *out = fopen(path, "w");
    if (!out) {
      debugPrintf("[ui] could not create %s\n", path);
      return;
    }
    fputs("[options]\n", out);
    fprintf(out, "touch = %s\n", mobile ? "true" : "false");
    fclose(out);
    debugPrintf("[ui] created settings.cfg: ui_mode=%s touch=%d\n", config.ui_mode, mobile);
    return;
  }

  char tmp_path[540];
  snprintf(tmp_path, sizeof(tmp_path), "%s.nx", path);
  FILE *out = fopen(tmp_path, "w");
  if (!out) {
    fclose(in);
    debugPrintf("[ui] could not create temporary settings file\n");
    return;
  }

  char line[1024];
  int in_options = 0;
  int touch_found = 0;

  while (fgets(line, sizeof(line), in)) {
    char *p = line;
    while (*p == ' ' || *p == '\t') p++;

    if (*p == '[') {
      in_options = !strncmp(p, "[options]", 9) &&
                   (p[9] == '\n' || p[9] == '\r' || p[9] == '\0');
      fputs(line, out);
      continue;
    }

    if (in_options) {
      char *eq = strchr(p, '=');
      if (eq) {
        char key[64];
        size_t n = (size_t)(eq - p);
        while (n && (p[n - 1] == ' ' || p[n - 1] == '\t')) n--;
        if (n > 0 && n < sizeof(key)) {
          memcpy(key, p, n);
          key[n] = '\0';
          if (!strcmp(key, "touch")) {
            fprintf(out, "touch = %s\n", mobile ? "true" : "false");
            touch_found = 1;
            continue;
          }
        }
      }
    }

    fputs(line, out);
  }

  if (!touch_found) {
    fputs(in_options ? "" : "\n[options]\n", out);
    fprintf(out, "touch = %s\n", mobile ? "true" : "false");
  }

  fclose(in);
  fclose(out);

  if (rename(tmp_path, path) != 0) {
    remove(tmp_path);
    debugPrintf("[ui] could not replace settings.cfg\n");
    return;
  }

  debugPrintf("[ui] settings.cfg forced ui_mode=%s touch=%d\n", config.ui_mode, mobile);
}
int main(void) {
  cpu_boost(1);

  // Megabonk ships the engine and game.pck as loose files next to the NRO, so an
  // NRO without ROMFS is normal here.
  if (R_FAILED(romfsInit()))
    debugPrintf(">> no NRO ROMFS, using loose files\n");

  // The bundled payload is read-only, so keep the user config and all generated
  // caches/overrides on SD instead of trying to write into romfs:/.
  mkdir(DEFAULT_SAVE_ROOT, 0777);

  // Resolve the ROMFS payload first; if it is absent, fall back to the launch
  // directory containing the loose Android libraries/assets.
  resolve_data_root();
  mkdir(config.save_root, 0777);

  char config_path[320], profile_path[320];
  snprintf(config_path, sizeof(config_path), "%s/%s", config.save_root, CONFIG_NAME);
  snprintf(profile_path, sizeof(profile_path), "%s/%s", config.save_root, CONFIG_TEST_NAME);
  if (read_config(config_path) != 0 && write_config(config_path) != 0)
    debugPrintf("[config] could not create %s\n", config_path);
  // save/config_test.txt (a test profile from the game's debug menu) over config.txt, after the
  // write above: its keys never end up in config.txt. Delete the file to go back (profile 'gewoon').
  {
    char applied[256];
    const int n = read_config_profile(profile_path, applied, sizeof(applied));
    if (n < 0) debugPrintf("[cfg] profiel: geen (%s is er niet)\n", CONFIG_TEST_NAME);
    else debugPrintf("[cfg] profiel: %s (uit %s)\n", n > 0 ? applied : "leeg", CONFIG_TEST_NAME);
  }

  // read_config() resets the runtime roots to their compile-time defaults.
  // Resolve once more so the bundled ROMFS payload remains authoritative.
  resolve_data_root();
  mkdir(config.save_root, 0777);

  check_syscalls();
  stats_open();
  nx_tune_report(); // thread_cores and the cores the process may use
  // config cpu_clock (0 = off) and load_boost. main() started FastLoad for the
  // boot; with a clock that high already it is not needed, and it slows the GPU.
  // load_boost 2: the boot boost goes on as the CPU-only one (FastLoad stays if
  // the rate does not stick); load_boost 0: no boost, the boot neither.
  if (nx_clock_init() && nx_clock_covers_fastload()) {
    cpu_boost(0);
    s_fastload = 0;
    nx_clock_apply();
  } else if (config.load_boost == 2 && nx_clock_boost_usable()) {
    cpu_boost(0); // apm Normal: the GPU back on its own clock
    if (nx_clock_boost(1, 1)) {
      s_fastload = 0;
      debugPrintf("[boost] boot boost: CPU 1785 MHz, the GPU keeps its clock (load_boost 2)\n");
    } else {
      cpu_boost(1);
    }
  } else if (config.load_boost == 0) {
    cpu_boost(0);
    s_fastload = 0;
  }
  check_data();
  apply_asset_hotfixes(); // restore game data files known to be missing from the APK export
  mkdir(config.save_root, 0777);
  // sync_ui_mode_setting(); -- writes Galaxy on Fire's user://settings.cfg
  {
    char cache[300];
    // Godot's GLES3 rasterizer creates user://shader_cache at boot; if that
    // make_dir goes through a code path our JNI DirAccess mishandles it prints
    // "Can't create shader cache folder ... user://" and disables ITS shader
    // cache. Pre-creating it here means Godot's change_dir("shader_cache")
    // succeeds and it never hits the failing make_dir path. (This is Godot's own
    // cache, separate from the mesa disk cache configured below.)
    snprintf(cache, sizeof(cache), "%s/shader_cache", config.save_root);
    mkdir(cache, 0777);
  }
  write_shader_overrides(); // stage our compat text shaders under <save_root>/_ovr
  setenv("HOME", config.save_root, 1);

  // GPU driver tuning, set BEFORE the GL driver comes up in egl_setup().
  // Persist the compiled-shader disk cache across launches so shaders don't
  // recompile every boot. MESA_GLTHREAD stays FALSE: a GL worker thread races
  // the driver's small-buffer allocator and corrupts its pool.
  {
    static char scache[300];
    snprintf(scache, sizeof(scache), "%s/shadercache", config.save_root);
    mkdir(scache, 0777);
    // Select the GL driver and point the gallium loader at it. The on-disk
    // shader cache (MESA_SHADER_CACHE_*, old MESA_GLSL_CACHE_* as aliases)
    // persists across launches, so shaders compile once.
    setenv("MESA_SWITCH_GL_DRIVER", "nvc0", 1);
    setenv("MESA_LOADER_DRIVER_OVERRIDE", "nouveau", 1);
    setenv("MESA_SHADER_CACHE_DIR", scache, 1);
    setenv("MESA_SHADER_CACHE_DISABLE", "false", 1);
    setenv("MESA_GLSL_CACHE_DIR", scache, 1);
    setenv("MESA_GLSL_CACHE_DISABLE", "false", 1);
    setenv("MESA_GLTHREAD", "false", 1);
    // NVK on the Switch: CPU/GPU cache-coherency mitigations. The GPFIFO is a
    // known hazard -- HOST_CACHED memory lets the GPU read stale data, and the
    // channel idle-times out (nvkmd type=8) -> VK_ERROR_DEVICE_LOST -> crash.
    // Mapping GPU memory CPU-uncached removes the race (costs bandwidth, not
    // correctness). NVK reads these at device/memory init, so set them now.
    setenv("NVK_SWITCH_CMD_MEM_CPU_UNCACHED", "1", 1);
    setenv("NVK_SWITCH_MEM_STREAM_CPU_UNCACHED", "1", 1);
    setenv("NVK_SWITCH_MAPPED_COMPLETION", "1", 1);
    debugPrintf("== mesa shader cache dir: %s ==\n", scache);
  }

  set_screen_size(config.screen_width, config.screen_height);

  // Decide the renderer ONCE, before any context: probe the static Vulkan (NVK).
  // If it comes up, e_setup's args pass --rendering-driver vulkan and we skip the
  // EGL/GLES3 context; egl_setup would have sized the NWindow, so do that here. If
  // the probe fails, fall back to the GLES3 context as before.
  s_use_vulkan = config.enable_vulkan && vulkan_shim_probe();
  debugPrintf(s_use_vulkan ? "== renderer: VULKAN (NVK) ==\n"
                           : "== renderer: GLES3 ==\n");
  sts2_c11_report();  // confirm the C11 mtx/cnd shim is in effect (not newlib's)
  call_once_report(); // confirm the call_once shim is in effect
  if (s_use_vulkan) {
    NWindow *win = nwindowGetDefault();
    if (win) nwindowSetDimensions(win, screen_width, screen_height);
  } else if (egl_setup() != 0) {
    fatal_error("Could not create the EGL/GLES3 context.");
  }

  debugPrintf("== Megabonk Switch wrapper booting; build " __DATE__ " " __TIME__ "; data_root=%s ==\n", config.data_root);
  debugPrintf("== EGL/GLES3 context created (%dx%d) ==\n", screen_width, screen_height);

  char cxx_path[320], game_path[320];
  snprintf(cxx_path, sizeof(cxx_path), "%s/%s", config.data_root, CXX_SO_NAME);
  snprintf(game_path, sizeof(game_path), "%s/%s", config.data_root, SO_NAME);

  // libc++ first so libgodot's C++ ABI imports resolve against it
  load_module(&cxx_mod, cxx_path, heap_so_base, CXX_SO_SLICE);
  void *game_base = (char *)heap_so_base + CXX_SO_SLICE;
  load_module(&game_mod, game_path, game_base, heap_so_limit - CXX_SO_SLICE);
  // the rest of the reserve is for GDExtension libraries the engine dlopen()s
  // later (ext_loader.c)
  const size_t so_used = CXX_SO_SLICE + game_mod.load_size;
  ext_loader_init((char *)heap_so_base + so_used, so_used < heap_so_limit ? heap_so_limit - so_used : 0);

  megabonk_resolve_imports(&cxx_mod);
  megabonk_resolve_imports(&game_mod);
  debugPrintf("== imports resolved ==\n");
  so_patch(&game_mod);

  // resolve exports before so_finalize maps the code and locks load_base out
  resolve_entry_points();
  jni_set_keyboard_callback(switch_keyboard_key);

  so_finalize(&cxx_mod);
  so_flush_caches(&cxx_mod);
  so_finalize(&game_mod);
  so_flush_caches(&game_mod);
  debugPrintf("== so_finalize ok; running init arrays ==\n");

  jni_init();
  tls_setup_guard();
  so_execute_init_array(&cxx_mod);
  so_execute_init_array(&game_mod);
  so_free_temp(&cxx_mod);
  so_free_temp(&game_mod);
  debugPrintf("== init arrays done ==\n");
  stats_mark("modules loaded + init arrays");

  // Asset pack: fold the ~4800 loose asset files into ONE indexed pack for fast
  // SD I/O. Opening loose files one-by-one on FAT is what stalls the intro/level
  // loads; a single indexed file replaces per-file directory lookups with an
  // in-memory index + sequential reads. Built ON-DEVICE from the user's own
  // assets the first time (nothing game-owned is shipped). Fully safe: if the
  // pack is missing or bad, asset_pack_active() stays false and every asset read
  // falls back to the loose files exactly as before. Overrides (_ovr) are never
  // packed, so the lighting/shader fixes keep working on top of the pack.
  if (config.assetpack && strncmp(config.data_root, "romfs:", 6) != 0) {
    char adir[512];
    snprintf(adir, sizeof(adir), "%s/assets", config.data_root);
    asset_pack_set_options(config.pack_shared_fd, config.pack_cache_kb, config.pack_miss_sd);
    if (!asset_pack_stale(adir, config.data_root) && asset_pack_open_existing(config.data_root)) {
      debugPrintf("[pack] mounted existing pack (%zu entries, %s names)\n", asset_pack_entry_count(),
                  asset_pack_legacy_names() ? "old cut" : "res://");
    } else {
      debugPrintf("[pack] building from loose assets (missing or assets updated; one-time, may take a bit)...\n");
      if (!asset_pack_build(adir, config.data_root)) {
        debugPrintf("[pack] build FAILED: %s -- using loose files\n", asset_pack_error());
      } else if (asset_pack_open_existing(config.data_root)) {
        debugPrintf("[pack] built + mounted (%zu entries)\n", asset_pack_entry_count());
      } else {
        debugPrintf("[pack] built but mount failed -- using loose files\n");
      }
    }
    if (asset_pack_active())
      debugPrintf("[pack] pack_shared_fd %d, pack_cache_kb %d, pack_miss_sd %d: a file the pack lacks %s\n",
                  config.pack_shared_fd, config.pack_cache_kb, config.pack_miss_sd,
                  asset_pack_miss_is_final() ? "is not looked for on the SD"
                                             : "is also looked for in assets/ on the SD");
  }

  // Touch-control defaults patched into the game's scripts (script_patch.c). Needs
  // the engine's zstd, so it runs after the init arrays -- and after the pack, so a
  // script can also be read from it.
  // script_patches_apply(); -- Galaxy on Fire touch-control patches, not for Megabonk

  // the game sees cwd="/" (getcwd_fake) and stray absolute writes are rebased
  // into save_root (sandbox_path); move the REAL cwd there too so any genuine
  // relative libc paths agree. The .so files were already loaded above.
  if (chdir(config.save_root) != 0)
    debugPrintf("!! chdir(%s) failed\n", config.save_root);

  padConfigureInput(8, HidNpadStyleSet_NpadStandard);
  padInitializeAny(&pad);
  hidInitializeTouchScreen();

  // Dedicated high-rate input sampler so button presses are never lost while the
  // game thread is stalled for seconds inside e_step (see s_pending_down).
  padInitializeAny(&s_ipad);
  s_ithread_run = 1;
  if (R_SUCCEEDED(threadCreate(&s_ithread, input_capture_thread, NULL, NULL, 0x4000, 0x2C, -2)))
    threadStart(&s_ithread);

  // HOME / sleep / close. Until here (the boot above) the libnx defaults apply:
  // the system freezes the process on HOME and kills it on Close.
  // - Exit lock: HOME > Close and power off now arrive as AppletMessage_ExitRequest
  //   instead of killing the process in the middle of a frame; the system waits up
  //   to 15 s for appletUnlockExit before it force-closes us (libnx applet.h).
  // - NoSuspend: the system no longer freezes the process mid-frame either; we get
  //   FocusStateChanged and the game thread stops stepping between frames, drops
  //   the CPU boost and pauses the game's audio. config.txt "home_suspend 1"
  //   restores the libnx default (the system freezes us; no pause of our own).
  appletLockExit();
  Result frc = appletSetFocusHandlingMode(config.home_suspend ? AppletFocusHandlingMode_SuspendHomeSleep
                                                             : AppletFocusHandlingMode_NoSuspend);
  debugPrintf("== applet: exit locked, focus mode %s (rc=0x%x) ==\n",
              config.home_suspend ? "SuspendHomeSleep" : "NoSuspend", (unsigned)frc);

  if (R_FAILED(threadCreate(&s_game_thread, game_thread_fn, NULL, NULL, 8 * 1024 * 1024, 0x2C, -2)))
    fatal_error("Could not create the game thread.");
  threadStart(&s_game_thread);
  nx_thread_begin(NX_THREAD_MAIN, "main (applet messages, watchdog, log)");

  int exit_requested = 0;
  int last_frames = -1;
  u64 stall_since = armGetSystemTick();
  while (s_game_running && !jni_quit_requested) {
    // Every queued applet message, not one per pass: HOME, sleep and close are
    // seen within one 8 ms tick even while the game thread is busy.
    u32 msg;
    while (!exit_requested && R_SUCCEEDED(appletGetMessage(&msg)))
      if (!appletProcessMessage(msg)) exit_requested = 1; // AppletMessage_ExitRequest
    if (exit_requested) break;

    const AppletFocusState fs = appletGetFocusState();
    const int focused = (fs == AppletFocusState_InFocus);
    if (focused != s_focused) {
      s_focused = focused;
      debugPrintf("[applet] focus %s (state %d)\n", focused ? "back" : "lost", (int)fs);
      // The game thread pauses after its current step; release the CPU boost now,
      // so a long load step cannot keep FastLoad clocks under the HOME menu.
      // cpu_clock: stock rate for the system while we are out of focus.
      if (!focused) { cpu_boost(0); nx_clock_stock(); }
      else nx_clock_apply();
    }
    // cpu_clock: the system may have reset the CPU (docked/handheld, apm);
    // not during FastLoad, which sets the CPU itself (the CPU-only boost is ours)
    if (s_focused) nx_clock_tick(__atomic_load_n(&s_boosted, __ATOMIC_ACQUIRE) && __atomic_load_n(&s_fastload, __ATOMIC_ACQUIRE));

    // hang watchdog: dump the game thread's stack once every 45 s of stall
    // (time out of focus does not count: the engine is paused on purpose)
    const u64 now = armGetSystemTick();
    if (!s_focused || s_frames_done != last_frames) {
      last_frames = s_frames_done;
      stall_since = now;
    } else if (armTicksToNs(now - stall_since) >= 45000000000ULL) {
      debugPrintf("[watchdog] no step completed for 45 s (steps done: %d)\n", s_frames_done);
      watchdog_dump();
      stall_since = now;
    }
    debugFlushIdle(); // log lines older than ~1 s go to the card
    svcSleepThread(8 * 1000 * 1000);
  }

  if (exit_requested)
    debugPrintf("== exit requested by the system (HOME > Close / power); stopping the engine ==\n");
  else if (jni_quit_requested)
    debugPrintf("== Exit requested by game; shutting down wrapper ==\n");
  debugFlush();

  // The game thread leaves its loop after the current step and shuts Godot down
  // (the game saves there). For a system close it gets EXIT_WAIT_NS, well inside
  // the system's 15 s; if it is stuck we leave without it.
  #define EXIT_WAIT_NS 10000000000ULL
  s_game_running = 0;
  s_ithread_run = 0;
  const int game_done =
    R_SUCCEEDED(svcWaitSynchronizationSingle(s_game_thread.handle, exit_requested ? EXIT_WAIT_NS : UINT64_MAX));
  if (game_done)
    threadClose(&s_game_thread);
  else
    debugPrintf("!! game thread still busy after %llu s; leaving without it\n",
                (unsigned long long)(EXIT_WAIT_NS / 1000000000ULL));
  if (s_ithread.handle && R_SUCCEEDED(svcWaitSynchronizationSingle(s_ithread.handle, 200000000ULL)))
    threadClose(&s_ithread);

  if (game_done && s_ctx != EGL_NO_CONTEXT) {
    eglMakeCurrent(s_dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    eglDestroyContext(s_dpy, s_ctx);
    eglDestroySurface(s_dpy, s_surf);
    eglTerminate(s_dpy);
  }

  nx_clock_exit(); // cpu_clock: the rate from before us
  debugPrintf("== wrapper exit (%s) ==\n", exit_requested ? "closed by the system" : "game quit");
  debugFlush();
  if (exit_requested) {
    __nx_applet_exit_mode = 1; // close the application, don't start the homebrew menu
    appletUnlockExit();
    if (!game_done)
      svcExitProcess();        // engine stuck: skip the libnx teardown it may still be using
  } else {
    appletUnlockExit();
  }

  extern void NX_NORETURN __libnx_exit(int rc);
  __libnx_exit(0);
  return 0;
}
