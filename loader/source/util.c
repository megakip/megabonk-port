/* util.c -- misc utility functions
 *
 * Copyright (C) 2021 fgsfds, Andy Nguyen
 *
 * This software may be modified and distributed under the terms
 * of the MIT license.  See the LICENSE file for details.
 */

#include <switch.h>
#include <reent.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>

#include "util.h"
#include "config.h"
#include "log_keep.h"

#if DEBUG_LOG

static int s_nxlinkSock = -1;
static FILE *s_log = NULL; // persistent log handle, fully buffered (see debugPrintf)

// Cheap logging. One session printed 1,081 engine warnings and every line used
// to be its own fflush to the SD card. Once the main loop runs, lines collect in
// a 64 KB buffer that reaches the card about once a second (debugFlushIdle from
// the main loop), at once for error/crash lines, and on focus loss and exit.
// The boot before that (main thread only, a few hundred lines) still flushes
// every line, so a boot hang leaves its last line on the card. Each distinct
// line is written at most LOG_REPEAT_CAP times; later copies are only counted,
// and the total is written when the log closes.
#define LOG_BUF_SIZE   (64 * 1024)
#define LOG_FLUSH_NS   1000000000ULL // oldest unflushed line reaches the card within ~1 s
#define LOG_REPEAT_CAP 20
#define LOG_SEEN_SLOTS 2048          // distinct lines tracked (power of two)
#define LOG_STR2(x) #x
#define LOG_STR(x) LOG_STR2(x)

static char s_log_buf[LOG_BUF_SIZE];
static char s_log_line[4096];        // formatting buffer, only used under s_log_lock
static volatile int s_log_lock = 0;
static int s_log_dirty = 0;          // bytes in s_log_buf that are not on the card yet
static int s_log_buffered = 0;       // set by the first debugFlushIdle (main loop running)
static u64 s_log_last_flush = 0;
static u64 s_seen_hash[LOG_SEEN_SLOTS];
static u32 s_seen_count[LOG_SEEN_SLOTS];
static unsigned s_seen_used = 0;
static unsigned long s_log_suppressed = 0;

// A spinlock, not a libnx Mutex: debugPrintf runs on engine threads that have
// no libnx thread vars, and in the crash handler of a thread that may have died
// holding it -- so it gives up after ~0.5 s instead of blocking forever.
static int log_lock(void) {
  for (int i = 0; i < 10000; i++) {
    if (!__atomic_exchange_n(&s_log_lock, 1, __ATOMIC_ACQUIRE)) return 1;
    svcSleepThread(i < 16 ? 0 : 50000);
  }
  return 0;
}

static void log_unlock(void) {
  __atomic_store_n(&s_log_lock, 0, __ATOMIC_RELEASE);
}

// Returns 1 when the line may be written, 0 when it is a repeat past the cap.
// *cap_hit is set on the copy that reaches the cap.
static int log_seen(const char *line, size_t n, int *cap_hit) {
  u64 h = 1469598103934665603ULL; // FNV-1a
  for (size_t i = 0; i < n; i++) { h ^= (unsigned char)line[i]; h *= 1099511628211ULL; }
  if (!h) h = 1;
  unsigned slot = (unsigned)(h >> 32) & (LOG_SEEN_SLOTS - 1);
  for (int probe = 0; probe < 32; probe++, slot = (slot + 1) & (LOG_SEEN_SLOTS - 1)) {
    if (s_seen_hash[slot] == h) {
      if (s_seen_count[slot] >= LOG_REPEAT_CAP) return 0;
      *cap_hit = (++s_seen_count[slot] == LOG_REPEAT_CAP);
      return 1;
    }
    if (!s_seen_hash[slot]) {
      if (s_seen_used >= LOG_SEEN_SLOTS * 3 / 4) return 1; // table full: stop capping
      s_seen_hash[slot] = h;
      s_seen_count[slot] = 1;
      s_seen_used++;
      return 1;
    }
  }
  return 1;
}

// Lines that must reach the card at once: errors, crash and hang dumps.
static int log_urgent(const char *s) {
  return strstr(s, "ERROR") || strstr(s, "FAIL") || strstr(s, "###") ||
         strstr(s, "[watchdog]") || strstr(s, "!!") || strstr(s, "fatal");
}

static void log_flush_locked(void) {
  _fflush_r(_GLOBAL_REENT, s_log);
  s_log_dirty = 0;
  s_log_last_flush = armGetSystemTick();
}

void debugFlush(void) {
  if (!s_log || !log_lock()) return;
  if (s_log && s_log_dirty) log_flush_locked();
  log_unlock();
}

void debugFlushIdle(void) {
  s_log_buffered = 1;
  if (!s_log || !s_log_dirty) return; // unlocked peek; rechecked below
  if (armTicksToNs(armGetSystemTick() - s_log_last_flush) < LOG_FLUSH_NS) return;
  debugFlush();
}

static void initNxLink(void) {
  if (R_FAILED(socketInitializeDefault()))
    return;
  s_nxlinkSock = nxlinkStdio();
  if (s_nxlinkSock < 0)
    socketExit();
}

static void deinitNxLink(void) {
  if (s_nxlinkSock >= 0) {
    close(s_nxlinkSock);
    socketExit();
    s_nxlinkSock = -1;
  }
}

// sdmc is mounted by the time userAppInit runs, so open the log once here
// instead of reopening it per line (the engine logs thousands of lines).
// The log of the run before moves to megabonk_debug.1.log first (log_keep.c, up to .5).
void userAppInit(void) {
  initNxLink();
  mkdir(DEFAULT_SAVE_ROOT, 0777);
  const int kept = keep_old_copies(LOG_PATH, LOG_KEEP);
  s_log = fopen(LOG_PATH, "w");
  if (!s_log) s_log = fopen(LOG_NAME, "w"); // fall back to the launch CWD
  if (s_log) {
    setvbuf(s_log, s_log_buf, _IOFBF, sizeof(s_log_buf)); // before the first write
    fputs("== megabonk log open ==\n", s_log);
    fprintf(s_log, "[log] earlier runs kept: megabonk_debug.1.log (the last one) .. .%d.log; %d moved now\n",
            LOG_KEEP, kept);
    fflush(s_log);
    s_log_last_flush = armGetSystemTick();
  }
}

void userAppExit(void) {
  if (s_log) {
    const int locked = log_lock();
    if (s_log_suppressed)
      fprintf(s_log, "[log] %lu repeated line(s) not written (each distinct line at most "
                     LOG_STR(LOG_REPEAT_CAP) " times)\n", s_log_suppressed);
    fclose(s_log); // flushes the buffer
    s_log = NULL;
    if (locked) log_unlock();
  }
  deinitNxLink();
}

#else

void debugFlush(void) {}
void debugFlushIdle(void) {}

#endif

// Shared TLS block for the engine stack-protector guard at tpidr_el0 + 0x28.
static uint8_t s_tls_block[0x1000] __attribute__((aligned(16)));

// Point tpidr_el0 straight at the guard block with msr, WITHOUT armSetTlsRw's
// getThreadVars path, so it works even on a thread that has no libnx TLS at all
// (tpidr_el0 == 0 -- the engine's Vulkan render/worker threads). no_stack_protector
// so this function never reads the canary it is about to install.
__attribute__((no_stack_protector))
static void heal_stack_guard(void) {
  *(uint64_t *)(s_tls_block + 0x28) = 0x0123456789ABCDEFull;
  armSetTlsRw(s_tls_block);
}

#if DEBUG_LOG
// The body of debugPrintf. The first `skip` bytes of the line (a time/frame prefix,
// see debugPrintfSkip) are left out of the repeat check.
__attribute__((no_stack_protector))
static void log_vwrite(size_t skip, const char *text, va_list list) {
  if (!s_log) return;
  // Use the GLOBAL reent explicitly, not the per-thread _REENT. Threads the
  // engine/driver spawn outside libnx have no per-thread reent, so plain
  // vfprintf/fflush (which resolve _REENT via __getreent) fault. The _r forms
  // with _GLOBAL_REENT touch only the always-valid global reent.
  if (!log_lock()) {
    // The lock holder died (a crash inside the logger): write straight through.
    _vfprintf_r(_GLOBAL_REENT, s_log, text, list);
    _fflush_r(_GLOBAL_REENT, s_log);
    return;
  }
  int n = s_log ? _vsnprintf_r(_GLOBAL_REENT, s_log_line, sizeof(s_log_line), text, list) : 0;
  if (n < 0) n = 0;
  if ((size_t)n >= sizeof(s_log_line)) n = sizeof(s_log_line) - 1; // truncated
  if (skip > (size_t)n) skip = 0;
  int cap_hit = 0;
  if (!n) {
    // nothing to write (or the log closed meanwhile)
  } else if (log_seen(s_log_line + skip, (size_t)n - skip, &cap_hit)) {
    _fwrite_r(_GLOBAL_REENT, s_log_line, 1, (size_t)n, s_log);
    if (cap_hit)
      _fputs_r(_GLOBAL_REENT, "[log] ^ written " LOG_STR(LOG_REPEAT_CAP)
               " times; further copies of this line are only counted\n", s_log);
    s_log_dirty = 1;
    // inline time check at 2 s: only a fallback while the main loop is busy
    if (!s_log_buffered || log_urgent(s_log_line) ||
        armTicksToNs(armGetSystemTick() - s_log_last_flush) >= 2 * LOG_FLUSH_NS)
      log_flush_locked();
  } else {
    s_log_suppressed++;
  }
  log_unlock();
}
#endif

// Point tpidr_el0 straight at the guard block with msr, WITHOUT armSetTlsRw's
// getThreadVars path, so it works even on a thread that has no libnx TLS at all
// (tpidr_el0 == 0 -- the engine's Vulkan render/worker threads). no_stack_protector
// so this function never reads the canary it is about to install.
__attribute__((no_stack_protector))
int debugPrintf(char *text, ...) {
#if DEBUG_LOG
  va_list list;
  heal_stack_guard(); // engine render/worker threads never ran tls_setup_guard()
  va_start(list, text);
  log_vwrite(0, text, list);
  va_end(list);
  // NOTE: no vprintf() to stdout here. On engine render/worker threads newlib's
  // per-thread _REENT is not set up (no libnx TLS), so _REENT->_stdout is NULL
  // and vprintf faults (NULL FILE* deref). The on-screen console is invisible on
  // Switch anyway; the log file (vfprintf above) is the only sink that matters.
#else
  (void)text;
#endif
  return 0;
}

// debugPrintf for lines that start with a prefix that changes every time (time,
// frame): the first `skip` bytes do not count for the repeat cap.
__attribute__((no_stack_protector))
int debugPrintfSkip(size_t skip, char *text, ...) {
#if DEBUG_LOG
  va_list list;
  heal_stack_guard();
  va_start(list, text);
  log_vwrite(skip, text, list);
  va_end(list);
#else
  (void)skip; (void)text;
#endif
  return 0;
}

void tls_setup_guard(void) {
  *(uint64_t *)(s_tls_block + 0x28) = 0x0123456789ABCDEFull;
  armSetTlsRw(s_tls_block);
}

// boost the CPU to 1785MHz while loading
void cpu_boost(int on) {
  appletSetCpuBoostMode(on ? ApmCpuBoostMode_FastLoad : ApmCpuBoostMode_Normal);
}

int ret0(void) { return 0; }

int retm1(void) { return -1; }
