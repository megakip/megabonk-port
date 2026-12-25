/* nx_tune.c -- Switch-side tuning of the loader: on which CPU core each thread
 * runs, the CPU clock while playing and for loads, the audio feeder's numbers,
 * and the rule of the load boost (bottom of the file).
 *
 * [B] The loader's own threads (the game thread, main(), the pad sampler and the
 * audio feeder) use threadCreate(..., 0x2C, -2): core 0, mask 0x1. [M] Switch
 * test 4 (19-10, "[thread]" lines): Godot's worker threads and Mesa's threads
 * (libnx pthreads, priority 0x3B [B]) get mask 0x7 and start on cores 1, 2 and 0.
 * Horizon lets threads of priority 0x2C on one core take turns only when the
 * running one blocks (only 59 = 0x3B is rotated, every 10 ms) [A, the kernel's
 * scheduler as we know it]; so the feeder, which runs Godot's whole mix for a
 * buffer, takes core 0 whenever the game thread waits (a Jolt barrier, the GPU)
 * and keeps it until it blocks, also when the game thread could go on [A]. A
 * lower thread on core 0 (0x3B) does not hold up the game thread: it is
 * preempted at once, and Horizon moves a waiting thread whose mask allows it
 * onto an idle core [A, idem].
 *
 * config.txt (all at the start of the thread, svcSetThreadCoreMask on itself,
 * mask = cores 1-2, the ideal core as below; core 3 is the system's):
 * - thread_cores 1 (default since 19-10): the loader's own threads but the game
 *   thread leave core 0: the feeder to core 2, main() and the pad sampler to
 *   core 1. Godot's and Mesa's threads keep mask 0x7, so they still use core 0
 *   while the game thread waits (at the Jolt barrier, for instance).
 * - thread_cores 2: also Godot's and Mesa's threads to cores 1-2 only (taking
 *   turns for the ideal core); the game thread has core 0 alone.
 * - thread_cores 0: nothing moves (before 19-10).
 * - audio_core / main_core 1 or 2: that core for the feeder / for main() and the
 *   pad sampler, whatever thread_cores says (audio_core 2 alone = only the feeder
 *   moves).
 * Safe because the threads that move by default never call the fake JNI, and
 * the engine only through Godot's mixing callback, which Godot itself runs on a
 * thread of its own on Android (OpenSL). Godot's threads, which may call JNI,
 * already ran on cores 1-2 next to the game thread [M]; the JNI local frames are
 * per thread now (jni_locals.c).
 *
 * MIT license; see LICENSE. */

#include <stdio.h>
#include <string.h>
#include <switch.h>

#include "config.h"
#include "util.h"
#include "nx_tune.h"

static const char *const k_kind[] = { "game", "main", "input", "audio", "engine", "mesa" };

#define THREAD_LOG_MAX 64 // "[thread]" lines per session
static int s_thread_logs;
static int s_next_core;   // thread_cores 2: Godot's and Mesa's threads take turns over 1 and 2

// The cores this process may use (InfoType_CoreMask), without core 0 (the game
// thread's) and core 3 (the system's).
static u32 free_cores(void) {
  static u32 mask;
  static int known;
  if (!known) {
    u64 m = 0;
    if (R_SUCCEEDED(svcGetInfo(&m, InfoType_CoreMask, CUR_PROCESS_HANDLE, 0))) mask = (u32)(m & 0x6);
    known = 1;
  }
  return mask;
}

int nx_thread_target_core(int kind) {
  switch (kind) {
  case NX_THREAD_GAME:
    return -1; // never: core 0 is the game thread's
  case NX_THREAD_AUDIO:
    if (config.audio_core == 1 || config.audio_core == 2) return config.audio_core;
    return config.thread_cores >= 1 ? 2 : -1;
  case NX_THREAD_MAIN:
  case NX_THREAD_INPUT:
    if (config.main_core == 1 || config.main_core == 2) return config.main_core;
    return config.thread_cores >= 1 ? 1 : -1;
  default: // Godot's and Mesa's threads: only thread_cores 2
    if (config.thread_cores != 2) return -1;
    return 1 + (__atomic_fetch_add(&s_next_core, 1, __ATOMIC_RELAXED) & 1);
  }
}

void nx_thread_begin(int kind, const char *what) {
  if (kind < NX_THREAD_GAME || kind > NX_THREAD_MESA) kind = NX_THREAD_MESA;
  if (!what) what = "";
  s32 ideal = -1;
  u64 mask = 0;
  const Result rc = svcGetThreadCoreMask(&ideal, &mask, CUR_THREAD_HANDLE);
  const u32 core = svcGetCurrentProcessorNumber();

  char moved[96] = "";
  const int target = nx_thread_target_core(kind);
  if (target > 0) {
    const u32 cores = free_cores();
    if (cores) {
      int pref = target;
      if (!(cores & (1u << pref))) pref = (cores & 2u) ? 1 : 2;
      const Result r2 = svcSetThreadCoreMask(CUR_THREAD_HANDLE, pref, cores);
      svcSleepThread(0); // yield: the kernel moves this thread off core 0
      if (R_SUCCEEDED(r2))
        snprintf(moved, sizeof(moved), " -> core %u (ideal %d, mask 0x%x)",
                 (unsigned)svcGetCurrentProcessorNumber(), pref, (unsigned)cores);
      else
        snprintf(moved, sizeof(moved), " -> svcSetThreadCoreMask failed (rc=0x%x)", (unsigned)r2);
    } else {
      snprintf(moved, sizeof(moved), " -> stays: the process may not use core 1 or 2");
    }
  }

  if (__atomic_fetch_add(&s_thread_logs, 1, __ATOMIC_RELAXED) < THREAD_LOG_MAX) {
    if (R_SUCCEEDED(rc))
      debugPrintf("[thread] %s %s: core %u (ideal %d, mask 0x%llx)%s\n", k_kind[kind], what, core,
                  (int)ideal, (unsigned long long)mask, moved);
    else
      debugPrintf("[thread] %s %s: core %u (core mask unknown, rc=0x%x)%s\n", k_kind[kind], what, core,
                  (unsigned)rc, moved);
  }
}

// ---------------------------------------------------------------------------
// Audio feeder (audio.c): the time in Godot's mixing callback. [O] after test 4:
// natik (the physics step outside the scripts) grew to 5-10 ms per tick on the
// Switch against 0.43 ms on the pc; one suspect is this mixing on core 0. One
// line per window: "[audio] mix X ms/s, max Y ms; N calls/s, resample Z ms/s,
// dry D, core C (S s)". X ms/s = X/10 % of one core; dry = buffers that found
// the hardware queue empty (a gap in the sound).
// ---------------------------------------------------------------------------
int nx_audio_note(NxAudioStats *s, unsigned long long now_ns, unsigned long long mix_ns,
                  unsigned long long conv_ns, int dry, unsigned core, char *line, unsigned long cap) {
  if (!s->start_ns) {
    memset(s, 0, sizeof(*s));
    s->start_ns = now_ns ? now_ns : 1;
  }
  s->calls++;
  s->mix_ns += mix_ns;
  if (mix_ns > s->mix_max_ns) s->mix_max_ns = mix_ns;
  s->conv_ns += conv_ns;
  if (dry) s->dry++;
  const unsigned long long span = now_ns > s->start_ns ? now_ns - s->start_ns : 0;
  if (span < NX_AUDIO_WINDOW_NS) return 0;
  // tenths: ms per s = ns / span * 1000
  const unsigned long long mix10 = s->mix_ns * 10000ull / span, conv10 = s->conv_ns * 10000ull / span;
  const unsigned long long calls10 = (unsigned long long)s->calls * 10000000000ull / span;
  const unsigned long long max100 = s->mix_max_ns / 10000ull, span10 = span / 100000000ull;
  snprintf(line, cap, "[audio] mix %llu.%llu ms/s, max %llu.%02llu ms; %llu.%llu calls/s, resample %llu.%llu ms/s, "
           "dry %u, core %u (%llu.%llu s)\n",
           mix10 / 10, mix10 % 10, max100 / 100, max100 % 100, calls10 / 10, calls10 % 10, conv10 / 10, conv10 % 10,
           s->dry, core, span10 / 10, span10 % 10);
  s->start_ns = now_ns;
  s->mix_ns = s->mix_max_ns = s->conv_ns = 0;
  s->calls = s->dry = 0;
  return 1;
}

// ---------------------------------------------------------------------------
// CPU clock while playing (config cpu_clock, MHz; 0 = off, the default: heat
// and battery are the user's call). Stock is 1020 MHz; FastLoad uses 1785 MHz, the
// highest rate Nintendo itself uses, so that is also our ceiling. Set through
// clkrst (8.0.0+) or pcv, as RetroArch and sys-clk do from homebrew. The system
// (apm) resets the CPU to its own rate whenever the boost mode changes, so main.c
// re-applies ours after every boost-off and nx_clock_tick checks every ~2 s.
// Our rate waits for the first boost-off (nx_clock_apply): main() runs the boot
// on FastLoad (1785 MHz), so e.g. 1224 set at init would slow the boot down, and
// the rate read at init is FastLoad's, not the stock one. With 1785 main() ends
// the boot boost at once and applies it (FastLoad would only slow the GPU).
//
// The CPU-only load boost (config load_boost 2, the default since 19-10): a load
// boost sets the CPU to 1785 MHz through the same service and leaves apm alone,
// so the GPU keeps its own clock. [M] FastLoad drops the GPU to 76.8 MHz: on
// 19-10 (test 4) the menu (GPU 17-19 ms per frame) took 135-166 ms per frame
// while a boost was on, at every return to the menu (10-16 frames) and twice in
// the menu's background load. [O] Not run on the hardware yet: the rate is read
// back after the first set; if it did not stick, every later boost is FastLoad
// again ("[clock] load_boost 2: ..." in the log). FastLoad also raises the memory
// clock (1600 MHz); the CPU-only boost does not [A, switchbrew's table of the
// performance modes].
// ---------------------------------------------------------------------------
#define FASTLOAD_MHZ 1785u
#define FASTLOAD_HZ (FASTLOAD_MHZ * 1000000u)
#define RATE_SLACK_HZ 10000000u // a read-back rate this close counts as set
static Mutex s_clock_lock;
static int s_clock_on;     // the service is open (cpu_clock or load_boost 2)
static int s_clock_clkrst; // 1: clkrst, 0: pcv
static ClkrstSession s_clk;
static u32 s_clock_hz;     // our rate while playing (cpu_clock); 0 = none: the system's own
static u32 s_stock_hz;     // the rate before us, back on HOME and at exit
static int s_stock_known;  // s_stock_hz was read (not the 1020 guess)
static int s_clock_fixes;  // times the system had changed it back
static volatile int s_clock_wait; // 1: our rate waits for the first nx_clock_apply (boost-off)
static volatile int s_boost_cpu;  // a CPU-only load boost is on
static int s_boost_cpu_ok;        // load_boost 2 and the rate stuck so far
static int s_boost_cpu_logged;

static Result clock_get(u32 *hz) {
  return s_clock_clkrst ? clkrstGetClockRate(&s_clk, hz) : pcvGetClockRate(PcvModule_CpuBus, hz);
}
static Result clock_set(u32 hz) {
  return s_clock_clkrst ? clkrstSetClockRate(&s_clk, hz) : pcvSetClockRate(PcvModule_CpuBus, hz);
}
// the rate we want now; 0 = nothing of ours (the system's own rate stands)
static u32 clock_target(void) {
  if (s_boost_cpu) return s_clock_hz > FASTLOAD_HZ ? s_clock_hz : FASTLOAD_HZ;
  if (s_clock_hz && !s_clock_wait) return s_clock_hz;
  return 0;
}

int nx_clock_init(void) {
  const int want_boost = config.load_boost == 2;
  if (config.cpu_clock <= 0 && !want_boost) return 0;
  s_clock_clkrst = hosversionAtLeast(8, 0, 0);
  Result rc;
  if (s_clock_clkrst) {
    rc = clkrstInitialize();
    if (R_SUCCEEDED(rc)) {
      rc = clkrstOpenSession(&s_clk, PcvModuleId_CpuBus, 3);
      if (R_FAILED(rc)) clkrstExit();
    }
  } else {
    rc = pcvInitialize();
  }
  if (R_FAILED(rc)) {
    debugPrintf("[clock] the %s service is not available (rc=0x%x):%s%s\n", s_clock_clkrst ? "clkrst" : "pcv",
                (unsigned)rc, config.cpu_clock > 0 ? " cpu_clock is not used, the CPU stays stock;" : "",
                want_boost ? " a load boost is FastLoad (load_boost 1)" : "");
    return 0;
  }
  // Our rate is set by the first nx_clock_apply: main.c right away when it covers
  // FastLoad (after its boost-off), else at the first boost-off. Now the CPU runs
  // on main()'s boot boost [A]: a 1785 here is FastLoad, not the stock rate.
  u32 now = 0;
  clock_get(&now);
  s_stock_known = now && now < FASTLOAD_HZ;
  s_stock_hz = s_stock_known ? now : 1020000000u;
  s_clock_on = 1;
  s_boost_cpu_ok = want_boost;
  s_boost_cpu = 0;
  s_clock_hz = 0;
  s_clock_wait = 0;
  if (config.cpu_clock > 0) {
    const u32 mhz = (u32)config.cpu_clock > FASTLOAD_MHZ ? FASTLOAD_MHZ : (u32)config.cpu_clock;
    s_clock_hz = mhz * 1000000u;
    s_clock_wait = 1;
    debugPrintf("[clock] cpu_clock %u MHz via %s%s: the CPU is at %u MHz now (boot boost); set at the first "
                "boost-off\n", mhz, s_clock_clkrst ? "clkrst" : "pcv",
                (u32)config.cpu_clock > FASTLOAD_MHZ ? " (capped at 1785)" : "", (unsigned)(now / 1000000u));
  }
  if (want_boost && !nx_clock_covers_fastload())
    debugPrintf("[clock] load_boost 2: a load boost sets only the CPU to %u MHz via %s; the GPU keeps its clock\n",
                FASTLOAD_MHZ, s_clock_clkrst ? "clkrst" : "pcv");
  return 1;
}

int nx_clock_covers_fastload(void) {
  return s_clock_on && s_clock_hz >= FASTLOAD_HZ;
}

int nx_clock_boost_usable(void) {
  return s_clock_on && s_boost_cpu_ok;
}

void nx_clock_apply(void) {
  if (!s_clock_on) return;
  mutexLock(&s_clock_lock);
  // The first time, after the boot boost: the system's own rate is the stock one
  // (a 1785 would still be FastLoad: then keep 1020).
  u32 was = 0;
  const int first = s_clock_wait;
  if (first && R_SUCCEEDED(clock_get(&was)) && was && was < FASTLOAD_HZ) {
    s_stock_hz = was;
    s_stock_known = 1;
  }
  s_clock_wait = 0;
  const u32 hz = clock_target();
  const Result rc = hz ? clock_set(hz) : 0;
  if (first) {
    u32 now = 0;
    clock_get(&now);
    debugPrintf("[clock] cpu_clock %u MHz after the boot boost: was %u MHz (stock %u), set rc=0x%x, now %u MHz\n",
                (unsigned)(s_clock_hz / 1000000u), (unsigned)(was / 1000000u),
                (unsigned)(s_stock_hz / 1000000u), (unsigned)rc, (unsigned)(now / 1000000u));
  }
  mutexUnlock(&s_clock_lock);
}

int nx_clock_boost(int on, int focused) {
  if (!s_clock_on) return 0;
  int done = 0;
  mutexLock(&s_clock_lock);
  if (on) {
    if (s_boost_cpu_ok) {
      // the stock rate, if not known yet: apm Normal is on now and nothing of ours is set
      u32 was = 0;
      if (focused && !s_stock_known && !clock_target() && R_SUCCEEDED(clock_get(&was)) && was && was < FASTLOAD_HZ) {
        s_stock_hz = was;
        s_stock_known = 1;
      }
      s_boost_cpu = 1;
      done = 1;
      if (focused) {
        const u32 want = clock_target();
        u32 now = 0;
        const Result rc = clock_set(want);
        const Result rc2 = clock_get(&now);
        if (R_FAILED(rc) || R_FAILED(rc2) || now + RATE_SLACK_HZ < want) {
          // did not stick: FastLoad from now on (main.c), our own rate back
          s_boost_cpu = 0;
          s_boost_cpu_ok = 0;
          done = 0;
          const u32 back = clock_target();
          clock_set(back ? back : s_stock_hz);
          debugPrintf("[clock] load_boost 2: the CPU did not go to %u MHz (set rc=0x%x, read rc=0x%x, %u MHz); "
                      "a load boost is FastLoad from now on\n", FASTLOAD_MHZ, (unsigned)rc, (unsigned)rc2,
                      (unsigned)(now / 1000000u));
        } else if (!s_boost_cpu_logged) {
          s_boost_cpu_logged = 1;
          debugPrintf("[clock] load_boost 2: CPU %u MHz for the load, the GPU keeps its clock\n",
                      (unsigned)(now / 1000000u));
        }
      }
    }
  } else if (s_boost_cpu) {
    s_boost_cpu = 0;
    done = 1;
    if (focused) { // out of focus main() already gave the system its stock rate
      const int first = s_clock_wait;
      s_clock_wait = 0; // the first boost-off: our play rate from now on
      const u32 hz = clock_target();
      const Result rc = clock_set(hz ? hz : s_stock_hz);
      if (first)
        debugPrintf("[clock] cpu_clock %u MHz after the boot boost (CPU-only boost; stock %u), set rc=0x%x\n",
                    (unsigned)(s_clock_hz / 1000000u), (unsigned)(s_stock_hz / 1000000u), (unsigned)rc);
    }
  }
  mutexUnlock(&s_clock_lock);
  return done;
}

void nx_clock_stock(void) {
  if (!s_clock_on) return;
  mutexLock(&s_clock_lock);
  clock_set(s_stock_hz);
  mutexUnlock(&s_clock_lock);
}

void nx_clock_tick(int fastload_on) {
  if (!s_clock_on || fastload_on) return;
  static u64 last;
  const u64 now = armGetSystemTick();
  if (last && armTicksToNs(now - last) < 2000000000ULL) return;
  last = now;
  mutexLock(&s_clock_lock);
  const u32 want = clock_target();
  u32 hz = 0;
  if (want && R_SUCCEEDED(clock_get(&hz)) && hz != want) {
    clock_set(want);
    if (++s_clock_fixes <= 10)
      debugPrintf("[clock] the CPU was at %u MHz; back to %u MHz\n", (unsigned)(hz / 1000000u),
                  (unsigned)(want / 1000000u));
  }
  mutexUnlock(&s_clock_lock);
}

void nx_clock_exit(void) {
  if (!s_clock_on) return;
  mutexLock(&s_clock_lock);
  s_boost_cpu = 0;
  const Result rc = clock_set(s_stock_hz);
  if (s_clock_clkrst) { clkrstCloseSession(&s_clk); clkrstExit(); }
  else pcvExit();
  s_clock_on = 0;
  mutexUnlock(&s_clock_lock);
  debugPrintf("[clock] back to %u MHz at exit (rc=0x%x); the system corrected it %d time(s)\n",
              (unsigned)(s_stock_hz / 1000000u), (unsigned)rc, s_clock_fixes);
}

// ---------------------------------------------------------------------------
// Load boost rule (see nx_tune.h and main.c boost_set). A load step: more than
// 100 ms AND more than 100 new asset opens; a GPU-bound gameplay step is slow
// too but opens few files. After the last load step the boost keeps exactly
// NX_BOOST_TAIL_FRAMES calm steps (it was '>': one more than the docs said).
// Boot: main() starts boosted, and the boot's big step does not come first. [M]
// On 19-10: step 0 took 1084 ms with 6 opens, step 1 was calm, step 2 took
// 11.3 s with 1102 opens. Counting calm steps from step 0 left no margin: with
// one more light step before it, the big step would run without the boost.
// So no calm steps are counted before the first step with more than 100 opens
// and never in the first NX_BOOT_WAIT_MIN steps; a boot without such a step
// waits at most NX_BOOT_WAIT_MAX steps. A boost-off (the game, HOME) ends the wait.
// Once the game has used "[nx] boost" itself, a load nobody announced no longer
// starts a FastLoad boost (see below); the CPU-only boost (load_boost 2) still
// does, as it costs the GPU nothing.
// ---------------------------------------------------------------------------
void nx_boost_rule_init(NxBoostRule *r) {
  r->steps = 0;
  r->calm = 0;
  r->boot_wait = 1;
  r->boot_big = 0;
  r->game_spoke = 0;
  r->boost_slows_gpu = 1;
}

int nx_boost_rule_step(NxBoostRule *r, int boosted, int game_boost, int game_said_off,
                       unsigned long long step_ms, int opens) {
  int act = NX_BOOST_KEEP;
  r->steps++;
  if (game_boost) { // an announced load: the boost until the game's "[nx] boost 0"
    r->calm = 0;
    if (!boosted) act = NX_BOOST_ON_GAME;
  } else if (step_ms > 100 && opens > 100) { // a load nobody announced
    r->calm = 0;
    // Not in the step where the game said "[nx] boost 0": that step was the
    // announced load itself. [A] Simulated on the frames of 19-10: the stage
    // build @1180 (31.8 s, 2861 opens [M]) ends with the first stage frame and
    // its "boost 0"; without this the boost came straight back on for 1181-1183
    // ('off (game)', 'on (load)', 'off (calm)').
    // Nor as FastLoad once the game speaks for itself: then the game announces
    // its loads, and what it did not announce it loads on purpose next to a
    // drawn screen. [M] 19-10 (test 4): after the menu's "boost 0" (@34) its
    // background load set off a boost @79-83, frames of 151-166 ms (the menu's
    // GPU on 76.8 MHz); the one @20-22 came before the game's first line.
    if (!boosted && !game_said_off && !(r->game_spoke && r->boost_slows_gpu)) act = NX_BOOST_ON_LOAD;
  } else if (boosted && !r->boot_wait && ++r->calm >= NX_BOOST_TAIL_FRAMES) {
    act = NX_BOOST_OFF_CALM; // after exactly NX_BOOST_TAIL_FRAMES calm steps
  }
  if (r->boot_wait) {
    if (opens > 100) r->boot_big = 1;
    if (!boosted || r->steps >= NX_BOOT_WAIT_MAX || (r->boot_big && r->steps >= NX_BOOT_WAIT_MIN))
      r->boot_wait = 0;
  }
  return act;
}

void nx_tune_report(void) {
  u64 m = 0;
  const Result rc = svcGetInfo(&m, InfoType_CoreMask, CUR_PROCESS_HANDLE, 0);
  static const char *const k_cores[] = {
    ": nothing moves",
    ": the loader's threads but the game thread go to cores 1-2 (audio feeder 2, main and pad sampler 1)",
    ": all threads but the game thread go to cores 1-2",
  };
  debugPrintf("[thread] thread_cores %d, audio_core %d, main_core %d; process core mask 0x%llx (rc=0x%x)%s\n",
              config.thread_cores, config.audio_core, config.main_core, (unsigned long long)m, (unsigned)rc,
              config.thread_cores >= 0 && config.thread_cores <= 2 ? k_cores[config.thread_cores] : "");
}
