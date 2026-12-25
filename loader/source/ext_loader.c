/* ext_loader.c -- GDExtension libraries (e.g. the godot-rust library of the
 * Megabonk remake) for the Android engine.
 *
 * OS_Android::open_dynamic_library() (Godot 4.7) dlopen()s the library path
 * from the .gdextension file -- or just its file name when the engine cannot
 * see that path as a file -- and the GDExtension loader then dlsym()s the entry
 * symbol (dlerror() != NULL means "not found"). dlopen_fake (egl_shim.c) hands
 * every name that is not a system/GPU library to ext_dlopen(), which loads the
 * .so with so_util from the first of:
 *   1. the path itself, when it names a file (SD card, after sandbox_path),
 *   2. <data_root>/<file name>, then APP_DIR/<file name>,
 *   3. the asset pack: the res:// path, else any entry with that file name.
 * The module is checked (only relocation types so_relocate knows, no ELF TLS),
 * relocated, resolved against the wrapper's import table plus the overrides
 * below, mapped as code, and its init array runs. dlsym() on the handle only
 * searches that module's exports. On failure dlopen() returns NULL and
 * dlerror() says why, so the engine logs "Can't open dynamic library ... Error:
 * ..." and keeps running without the extension.
 *
 * Memory: the module goes into what is left of the .so reserve after the
 * engine (main.c), or into a page-aligned heap block when that is too small.
 * Modules are never unloaded (dlclose is a no-op).
 *
 * MIT license; see LICENSE. */

#include <switch.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <string.h>
#include <malloc.h>
#include <errno.h>
#include <time.h>
#include <unistd.h>

#include "ext_loader.h"
#include "so_util.h"
#include "imports.h"
#include "config.h"
#include "util.h"
#include "libc_shim.h"
#include "asset_pack.h"
#include "egl_shim.h"

#define EXT_MAX_MODULES 4

typedef struct {
  so_module mod;
  char file[64];   // bare file name: the dlopen identity
  char from[320];  // where it was read from (for the log)
  int live;
  int refs;
} ExtModule;

static ExtModule s_mods[EXT_MAX_MODULES];
static Mutex s_lock;
static char *s_arena;
static size_t s_arena_left;

static char s_err[480];
static int s_err_set;

static void set_error(int urgent, const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(s_err, sizeof(s_err), fmt, ap);
  va_end(ap);
  s_err_set = 1;
  debugPrintf("%s[ext] %s\n", urgent ? "!! " : "", s_err);
}

const char *ext_dlerror(void) {
  if (!s_err_set)
    return NULL;
  s_err_set = 0;
  return s_err;
}

// bionic errno values (the extension is bionic-ABI code; newlib's differ)
#define B_EINTR     4
#define B_EAGAIN    11
#define B_ENOMEM    12
#define B_EFAULT    14
#define B_EINVAL    22
#define B_ENOSYS    38
#define B_ETIMEDOUT 110

// ---------------------------------------------------------------------------
// pthread keys. libnx has only 12 TLS slots per thread for everything, and
// Rust's std on Android (thread_local! over pthread keys, one key per
// variable) wants a dozen keys for gdext alone. Multiplex them over ONE libnx
// slot holding a per-thread value array. Key numbers are never reused, so a
// deleted key can't hand its stale per-thread values to a new one.
// ---------------------------------------------------------------------------

#define EXT_MAX_KEYS        256
#define EXT_DTOR_ITERATIONS 4 // PTHREAD_DESTRUCTOR_ITERATIONS

static s32 s_tls_slot = -1;
static void (*s_key_dtor[EXT_MAX_KEYS])(void *);
static int s_next_key = 1; // 0 stays unused: Rust's LazyKey treats 0 as "unset"
static Mutex s_key_lock;

// libnx calls this at thread exit with the thread's value array
static void ext_tls_thread_exit(void *p) {
  void **vals = p;
  // destructors may read/set keys again: keep the array reachable meanwhile
  threadTlsSet(s_tls_slot, vals);
  for (int iter = 0; iter < EXT_DTOR_ITERATIONS; iter++) {
    int again = 0;
    for (int k = 1; k < EXT_MAX_KEYS; k++) {
      void (*dtor)(void *) = s_key_dtor[k];
      void *v = vals[k];
      if (!v || !dtor)
        continue;
      vals[k] = NULL; // POSIX: the value is NULL while its destructor runs
      dtor(v);
      again = 1;
    }
    if (!again)
      break;
  }
  threadTlsSet(s_tls_slot, NULL);
  free(vals);
}

static void **ext_tls_values(int create) {
  if (s_tls_slot < 0)
    return NULL;
  void **vals = threadTlsGet(s_tls_slot);
  if (!vals && create) {
    vals = calloc(EXT_MAX_KEYS, sizeof(void *));
    if (vals)
      threadTlsSet(s_tls_slot, vals);
  }
  return vals;
}

static int ext_pthread_key_create(int *key, void (*dtor)(void *)) {
  if (!key)
    return B_EINVAL;
  if (s_tls_slot < 0) {
    debugPrintf("!! [ext] pthread_key_create: no libnx TLS slot\n");
    return B_EAGAIN;
  }
  mutexLock(&s_key_lock);
  if (s_next_key >= EXT_MAX_KEYS) {
    mutexUnlock(&s_key_lock);
    debugPrintf("!! [ext] pthread_key_create: all %d keys used\n", EXT_MAX_KEYS);
    return B_EAGAIN;
  }
  const int k = s_next_key++;
  s_key_dtor[k] = dtor;
  mutexUnlock(&s_key_lock);
  *key = k;
  return 0;
}

static int ext_pthread_key_delete(int key) {
  if (key <= 0 || key >= EXT_MAX_KEYS)
    return B_EINVAL;
  s_key_dtor[key] = NULL;
  void **vals = ext_tls_values(0);
  if (vals)
    vals[key] = NULL;
  return 0;
}

static void *ext_pthread_getspecific(int key) {
  if (key <= 0 || key >= EXT_MAX_KEYS)
    return NULL;
  void **vals = ext_tls_values(0);
  return vals ? vals[key] : NULL;
}

static int ext_pthread_setspecific(int key, const void *value) {
  if (key <= 0 || key >= EXT_MAX_KEYS)
    return B_EINVAL;
  void **vals = ext_tls_values(value != NULL);
  if (!vals)
    return value ? B_ENOMEM : 0;
  vals[key] = (void *)value;
  return 0;
}

// ---------------------------------------------------------------------------
// syscall(): futex (Rust's std Mutex/Condvar/Once/RwLock/park sleep on it)
// over the kernel's address arbiter, and getrandom (HashMap seeds). Kept to
// extensions: the engine's own syscall() import stays the old shim.
// ---------------------------------------------------------------------------

#define SYS_FUTEX     98
#define SYS_GETTID    178
#define SYS_GETRANDOM 278

#define FUTEX_WAIT           0
#define FUTEX_WAKE           1
#define FUTEX_WAIT_BITSET    9
#define FUTEX_WAKE_BITSET    10
#define FUTEX_PRIVATE_FLAG   128
#define FUTEX_CLOCK_REALTIME 256

static int64_t ts_ns(const struct timespec *ts) {
  return (int64_t)ts->tv_sec * 1000000000ll + ts->tv_nsec;
}

static long ext_futex(uint32_t *uaddr, int op, uint32_t val, const struct timespec *ts) {
  const int cmd = op & ~(FUTEX_PRIVATE_FLAG | FUTEX_CLOCK_REALTIME);
  switch (cmd) {
    case FUTEX_WAIT:
    case FUTEX_WAIT_BITSET: {
      // the bitset (Rust passes all ones) is ignored: extra wakeups are allowed
      int64_t timeout = -1; // no timeout
      if (ts) {
        timeout = ts_ns(ts);
        if (cmd == FUTEX_WAIT_BITSET) { // absolute deadline
          struct timespec now;
          clock_gettime((op & FUTEX_CLOCK_REALTIME) ? CLOCK_REALTIME : CLOCK_MONOTONIC, &now);
          timeout -= ts_ns(&now);
        }
        if (timeout < 0)
          timeout = 0;
      }
      const Result rc = svcWaitForAddress(uaddr, ArbitrationType_WaitIfEqual, (s64)(s32)val, timeout);
      if (R_SUCCEEDED(rc))
        return 0;
      errno = (rc == KERNELRESULT(TimedOut)) ? B_ETIMEDOUT
            : (rc == KERNELRESULT(InvalidState)) ? B_EAGAIN // *uaddr != val
            : B_EINTR;                                      // callers retry
      return -1;
    }
    case FUTEX_WAKE:
    case FUTEX_WAKE_BITSET:
      svcSignalToAddress(uaddr, SignalType_Signal, 0, (val >= 0x7fffffffu) ? -1 : (s32)val);
      // Horizon does not report how many threads woke; "none" makes Rust's
      // RwLock wake the readers too, which is always safe
      return 0;
    default:
      errno = B_ENOSYS;
      return -1;
  }
}

static long ext_getrandom(void *buf, size_t len, unsigned flags) {
  (void)flags;
  if (!buf && len) {
    errno = B_EFAULT;
    return -1;
  }
  randomGet(buf, len);
  return (long)len;
}

static long ext_syscall(long number, ...) {
  long a[6];
  va_list ap;
  va_start(ap, number);
  for (int i = 0; i < 6; i++)
    a[i] = va_arg(ap, long); // AArch64: all from the register save area
  va_end(ap);

  switch (number) {
    case SYS_FUTEX:
      return ext_futex((uint32_t *)a[0], (int)a[1], (uint32_t)a[2], (const struct timespec *)a[3]);
    case SYS_GETRANDOM:
      return ext_getrandom((void *)a[0], (size_t)a[1], (unsigned)a[2]);
    case SYS_GETTID:
      return syscall_fake(SYS_GETTID);
    default:
      errno = B_ENOSYS;
      return -1;
  }
}

// ---------------------------------------------------------------------------
// stdout/stderr (Rust panic messages, eprintln!) go to the log, line by line
// ---------------------------------------------------------------------------

static Mutex s_out_lock;
static char s_out_line[2][512];
static size_t s_out_len[2];

static void ext_out(int fd, const char *p, size_t n) {
  const int i = fd - 1; // 0 = stdout, 1 = stderr
  mutexLock(&s_out_lock);
  for (size_t k = 0; k < n; k++) {
    const char c = p[k];
    if (c == '\n' || s_out_len[i] == sizeof(s_out_line[i]) - 1) {
      s_out_line[i][s_out_len[i]] = 0;
      debugPrintf("%s[ext %s] %s\n", i ? "!! " : "", i ? "stderr" : "stdout", s_out_line[i]);
      s_out_len[i] = 0;
      if (c == '\n')
        continue;
    }
    s_out_line[i][s_out_len[i]++] = c;
  }
  mutexUnlock(&s_out_lock);
}

static ssize_t ext_write(int fd, const void *buf, size_t n) {
  if (fd == 1 || fd == 2) {
    ext_out(fd, buf, n);
    return (ssize_t)n;
  }
  return write(fd, buf, n);
}

struct ext_iovec { void *base; size_t len; }; // bionic struct iovec

static ssize_t ext_writev(int fd, const struct ext_iovec *iov, int count) {
  ssize_t total = 0;
  for (int i = 0; i < count; i++) {
    if (!iov[i].len)
      continue;
    const ssize_t w = ext_write(fd, iov[i].base, iov[i].len);
    if (w < 0)
      return total ? total : w;
    total += w;
    if ((size_t)w < iov[i].len)
      break;
  }
  return total;
}

__attribute__((noreturn)) static void ext_abort(void) {
  debugPrintf("!! [ext] abort() called by a GDExtension (a Rust panic that could not unwind, "
              "or a failed runtime check); the lines above say why\n");
  debugFlush();
  abort();
}

// Rust's std hands the panic message to this (found via dlsym) before abort()
static void ext_set_abort_message(const char *msg) {
  debugPrintf("!! [ext] abort message: %s\n", msg ? msg : "(none)");
}

static void *ext_dlsym_import(void *handle, const char *symbol);

// Imports that differ from the engine's (looked up before the shared import
// table, imports.c), plus libc names the engine never imports.
static const DynLibFunction k_ext_overrides[] = {
  { "pthread_key_create", (uintptr_t)&ext_pthread_key_create },
  { "pthread_key_delete", (uintptr_t)&ext_pthread_key_delete },
  { "pthread_getspecific", (uintptr_t)&ext_pthread_getspecific },
  { "pthread_setspecific", (uintptr_t)&ext_pthread_setspecific },
  { "syscall", (uintptr_t)&ext_syscall },
  { "getrandom", (uintptr_t)&ext_getrandom },
  { "write", (uintptr_t)&ext_write },
  { "writev", (uintptr_t)&ext_writev },
  { "abort", (uintptr_t)&ext_abort },
  { "android_set_abort_message", (uintptr_t)&ext_set_abort_message },
  { "dlsym", (uintptr_t)&ext_dlsym_import },
  { "lseek64", (uintptr_t)&lseek_fake },
  { "bcmp", (uintptr_t)&memcmp },
};
static const size_t k_ext_overrides_count = sizeof(k_ext_overrides) / sizeof(*k_ext_overrides);

// Rust's std looks optional libc functions up with dlsym(RTLD_DEFAULT, name)
// (weak! macro): answer those from the extension's view of the imports first
static void *ext_dlsym_import(void *handle, const char *symbol) {
  if (symbol && (handle == NULL || handle == (void *)-1L)) { // RTLD_DEFAULT, RTLD_NEXT
    for (size_t i = 0; i < k_ext_overrides_count; i++)
      if (!strcmp(symbol, k_ext_overrides[i].symbol))
        return (void *)k_ext_overrides[i].func;
  }
  return dlsym_fake(handle, symbol);
}

static DynLibFunction *ext_import_table(int *count) {
  static DynLibFunction *table;
  static int n;
  if (!table) {
    int global_n = 0;
    const DynLibFunction *global = megabonk_import_table(&global_n);
    const int own_n = (int)k_ext_overrides_count;
    DynLibFunction *t = malloc((size_t)(own_n + global_n) * sizeof(*t));
    if (!t) {
      *count = 0;
      return NULL;
    }
    memcpy(t, k_ext_overrides, own_n * sizeof(*t));
    memcpy(t + own_n, global, (size_t)global_n * sizeof(*t));
    n = own_n + global_n;
    table = t;
  }
  *count = n;
  return table;
}

// ---------------------------------------------------------------------------
// dlopen
// ---------------------------------------------------------------------------

void ext_loader_init(void *arena, size_t arena_size) {
  s_arena = arena;
  s_arena_left = arena_size;
  debugPrintf("[ext] GDExtension loader: %u KB of .so reserve left\n", (unsigned)(arena_size >> 10));
}

// libraries the engine dlopen()s that are not extensions: they keep the old
// fake-handle behaviour (GL/EGL bridge, static Vulkan, import-table dlsym)
static int is_system_lib(const char *file) {
  static const char *const prefixes[] = {
    "libEGL", "libGL", "libvulkan", "libOpenSLES", "libandroid", "liblog",
    "libc.so", "libm.so", "libdl.so", "libz.so", "libc++", "libgodot_android",
    "libcamera2ndk", "libmediandk", "libopenxr_loader", "libiconv", "libcharset",
    "libnativewindow", "libaaudio", "libjnigraphics", "libbinder_ndk",
  };
  for (size_t i = 0; i < sizeof(prefixes) / sizeof(*prefixes); i++)
    if (!strncmp(file, prefixes[i], strlen(prefixes[i])))
      return 1;
  return 0;
}

static const char *file_part(const char *path) {
  const char *slash = strrchr(path, '/');
  return slash ? slash + 1 : path;
}

static int read_whole_file(const char *path, void **data, size_t *size) {
  FILE *f = fopen(path, "rb");
  if (!f)
    return 0;
  long n = -1;
  if (fseek(f, 0, SEEK_END) == 0)
    n = ftell(f);
  if (n <= 0 || fseek(f, 0, SEEK_SET) != 0) {
    fclose(f);
    return 0;
  }
  void *buf = malloc((size_t)n);
  if (!buf || fread(buf, 1, (size_t)n, f) != (size_t)n) {
    free(buf);
    fclose(f);
    return 0;
  }
  fclose(f);
  *data = buf;
  *size = (size_t)n;
  return 1;
}

// find the file; on success *data is a malloc'd image and from names its origin
static int find_library(const char *path, const char *file, void **data, size_t *size,
                        char *from, size_t from_size, char *tried, size_t tried_size) {
  char buf[640];
  tried[0] = 0;

  // 1. the path itself (the engine's own copy, or a full SD path)
  if (path[0] == '/' || strchr(path, ':')) {
    const char *p = (path[0] == '/') ? sandbox_path(path, buf, sizeof(buf)) : path;
    if (strncmp(path, "res://", 6) != 0) {
      if (read_whole_file(p, data, size)) {
        snprintf(from, from_size, "%s", p);
        return 1;
      }
      snprintf(tried + strlen(tried), tried_size - strlen(tried), "%s", p);
    }
  }

  // 2. next to the engine files on the SD card
  const char *dirs[2] = { config.data_root, strcmp(config.data_root, APP_DIR) ? APP_DIR : NULL };
  for (int i = 0; i < 2; i++) {
    if (!dirs[i])
      continue;
    snprintf(buf, sizeof(buf), "%s/%s", dirs[i], file);
    if (read_whole_file(buf, data, size)) {
      snprintf(from, from_size, "%s", buf);
      return 1;
    }
    snprintf(tried + strlen(tried), tried_size - strlen(tried), "%s%s", tried[0] ? ", " : "", buf);
  }

  // 3. the asset pack (when game.pck carried the .so as a plain file)
  if (asset_pack_active()) {
    const char *rel = path;
    if (!strncmp(rel, "res://", 6))
      rel += 6;
    while (*rel == '/')
      rel++;
    if (strchr(rel, '/') && asset_pack_read_all_relative(rel, data, size)) {
      snprintf(from, from_size, "asset pack: %s", rel);
      return 1;
    }
    const size_t n = asset_pack_entry_count();
    for (size_t i = 0; i < n; i++) {
      const char *entry = asset_pack_entry_path(i);
      if (entry && !strcmp(file_part(entry), file) && asset_pack_read_all_relative(entry, data, size)) {
        snprintf(from, from_size, "asset pack: %s", entry);
        return 1;
      }
    }
    snprintf(tried + strlen(tried), tried_size - strlen(tried), "%sthe asset pack", tried[0] ? ", " : "");
  }
  return 0;
}

static ExtModule *load_library(const char *path, const char *file) {
  ExtModule *e = NULL;
  for (int i = 0; i < EXT_MAX_MODULES; i++) {
    if (!s_mods[i].live) {
      e = &s_mods[i];
      break;
    }
  }
  if (!e) {
    set_error(1, "%s: too many extension libraries (max %d)", file, EXT_MAX_MODULES);
    return NULL;
  }
  memset(e, 0, sizeof(*e));
  strlcpy(e->file, file, sizeof(e->file));

  // the libnx TLS slot behind the extensions' pthread keys; claimed only once
  // an extension is really loaded, so the engine keeps all slots otherwise
  if (s_tls_slot < 0 && (s_tls_slot = threadTlsAlloc(ext_tls_thread_exit)) < 0) {
    set_error(1, "%s: no free libnx TLS slot for its thread-local variables", file);
    return NULL;
  }

  void *image = NULL;
  size_t size = 0;
  char tried[640];
  if (!find_library(path, file, &image, &size, e->from, sizeof(e->from), tried, sizeof(tried))) {
    set_error(1, "%s not found (looked in: %s); put it next to megabonk_nx.nro", file, tried);
    return NULL;
  }

  char why[160];
  if (so_check_image(image, size, why, sizeof(why)) != 0) {
    free(image);
    set_error(1, "%s (%s) cannot be loaded: %s", file, e->from, why);
    return NULL;
  }

  int table_n = 0;
  DynLibFunction *table = ext_import_table(&table_n);
  const size_t need = so_image_load_size(image, size);
  const int in_arena = need <= s_arena_left;
  void *base = in_arena ? (void *)s_arena : memalign(0x1000, need);
  if (!table || !base) {
    free(image);
    set_error(1, "%s: out of memory (%u KB needed)", file, (unsigned)(need >> 10));
    return NULL;
  }

  const int rc = so_load_image(&e->mod, file, image, size, base, need); // owns image now
  if (rc < 0) {
    if (!in_arena)
      free(base);
    set_error(1, "%s (%s): so_load failed (%d)", file, e->from, rc);
    return NULL;
  }
  if (in_arena) {
    s_arena += need;
    s_arena_left -= need;
  }

  so_relocate(&e->mod);
  const int missing = so_resolve(&e->mod, table, table_n, 1);
  so_finalize(&e->mod);
  so_flush_caches(&e->mod);
  debugPrintf("[ext] %s: loaded from %s at %p (%u KB, %s)\n", file, e->from,
              e->mod.load_virtbase, (unsigned)(need >> 10), in_arena ? ".so reserve" : "heap");
  if (missing)
    debugPrintf("!! [ext] %s: %d unresolved imports (named above); calling one crashes. "
                "Add them to k_ext_overrides (ext_loader.c)\n", file, missing);

  so_execute_init_array(&e->mod);
  so_free_temp(&e->mod);
  e->live = 1;
  e->refs = 1;
  debugPrintf("[ext] %s: init array done\n", file);
  return e;
}

int ext_dlopen(const char *filename, void **out) {
  if (!filename || !filename[0])
    return 0;
  const char *file = file_part(filename);
  if (!strstr(file, ".so") || is_system_lib(file))
    return 0;
  // from here on it is ours: a fake handle would make the engine call a NULL
  // entry point (dlsym_fake finds nothing, dlerror said nothing)
  *out = NULL;
  if (strlen(file) >= sizeof(((ExtModule *)0)->file)) {
    set_error(1, "%s: file name too long (max %d characters)", file, (int)sizeof(((ExtModule *)0)->file) - 1);
    return 1;
  }

  mutexLock(&s_lock);
  debugPrintf("[ext] dlopen(\"%s\")\n", filename);
  ExtModule *e = NULL;
  for (int i = 0; i < EXT_MAX_MODULES; i++) {
    if (s_mods[i].live && !strcmp(s_mods[i].file, file)) {
      e = &s_mods[i];
      e->refs++;
      break;
    }
  }
  if (!e)
    e = load_library(filename, file);
  mutexUnlock(&s_lock);

  *out = e;
  return 1;
}

static ExtModule *ext_from_handle(void *handle) {
  if ((uintptr_t)handle < (uintptr_t)&s_mods[0] || (uintptr_t)handle >= (uintptr_t)&s_mods[EXT_MAX_MODULES])
    return NULL;
  ExtModule *e = handle;
  return e->live ? e : NULL;
}

int ext_dlsym(void *handle, const char *symbol, void **out) {
  ExtModule *e = ext_from_handle(handle);
  if (!e)
    return 0;
  const uintptr_t addr = so_find_export(&e->mod, symbol);
  if (!addr)
    set_error(0, "%s: undefined symbol %s", e->file, symbol);
  else
    debugPrintf("[ext] dlsym(%s, %s) = %p\n", e->file, symbol, (void *)addr);
  *out = (void *)addr;
  return 1;
}

int ext_dlclose(void *handle) {
  ExtModule *e = ext_from_handle(handle);
  if (!e)
    return 0;
  if (e->refs > 0)
    e->refs--; // stays loaded: unloading code that registered classes is not worth the risk
  return 1;
}
