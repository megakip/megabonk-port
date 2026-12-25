/* nx_tune.h -- Switch-side tuning of the loader: on which CPU core each thread
 * runs (config thread_cores, audio_core, main_core), the CPU clock (config
 * cpu_clock, load_boost), the load boost's rule and the audio feeder's numbers.
 * MIT license; see LICENSE. */

#ifndef __NX_TUNE_H__
#define __NX_TUNE_H__

// Kinds of threads, for the log and for the core placement.
enum {
  NX_THREAD_GAME,   // the game thread: GodotLib.step, the engine's main thread
  NX_THREAD_MAIN,   // main(): applet messages, watchdog, log flush
  NX_THREAD_INPUT,  // the pad sampler (main.c)
  NX_THREAD_AUDIO,  // the audio feeder; runs Godot's mixing callback (audio.c)
  NX_THREAD_ENGINE, // a thread Godot creates (pthread_create from libgodot)
  NX_THREAD_MESA,   // any other pthread: Mesa/NVK workers, C11 threads
};

// First thing on a new thread, on that thread: logs once on which core it runs
// ("[thread] ..."), and moves it per config thread_cores / audio_core / main_core
// (nx_tune.c; the game thread never moves). `what` names it in the log.
void nx_thread_begin(int kind, const char *what);
// The core nx_thread_begin puts a thread of this kind on (its ideal core; the
// mask is the cores 1-2): 1 or 2, or -1 = it stays where it was made.
int nx_thread_target_core(int kind);

// Audio feeder (audio.c): the time in Godot's mixing callback, as one log line
// every NX_AUDIO_WINDOW_NS ("[audio] mix X ms/s, max Y ms ..."). nx_audio_note
// adds one call; it returns 1 and fills `line` when the window is full.
#define NX_AUDIO_WINDOW_NS 10000000000ULL
typedef struct {
  unsigned long long start_ns; // window start (0 = not started)
  unsigned long long mix_ns, mix_max_ns, conv_ns;
  unsigned calls, dry;
} NxAudioStats;
// now_ns: the clock; mix_ns: this call of the callback; conv_ns: resampling the
// buffer before it; dry: 1 = the hardware queue had run empty before this buffer
// (a gap in the sound); core: where the feeder runs now.
int nx_audio_note(NxAudioStats *s, unsigned long long now_ns, unsigned long long mix_ns,
                  unsigned long long conv_ns, int dry, unsigned core, char *line, unsigned long cap);

// One log line: thread_cores and the cores the process may use (main(), after
// the config is read).
void nx_tune_report(void);

// CPU clock while playing (config cpu_clock, MHz; 0 = off) and the CPU-only load
// boost (config load_boost 2). All are no-ops when both are off or the clock
// service did not open.
int  nx_clock_init(void);            // main(), once: open clkrst/pcv; 1 = active. Our rate is
                                     // set by the first nx_clock_apply (after the boot boost)
int  nx_clock_covers_fastload(void); // our rate >= FastLoad's 1785 MHz: FastLoad would only slow the GPU
void nx_clock_apply(void);           // set our rate (again): after a boost-off or HOME, apm reset it
void nx_clock_stock(void);           // the rate from before us (HOME)
void nx_clock_tick(int fastload_on); // main loop: every ~2 s, put ours back if the system changed it
void nx_clock_exit(void);            // at exit: the rate from before us, close the service
// Load boost through the clock service (load_boost 2): the CPU at FastLoad's
// 1785 MHz, the GPU keeps its own clock. on: 1 = done, 0 = not possible (off,
// no service, or the rate did not stick: then never again; main.c uses FastLoad).
// off: 1 = it was ours and is undone (the rate back when `focused`), 0 = it was
// not ours. main.c boost_set calls it under its lock.
int  nx_clock_boost(int on, int focused);
int  nx_clock_boost_usable(void);    // load_boost 2 can be used (service open, the rate stuck so far)

// The load boost's rule for the step loop (main.c; here so the host test runs it):
// after every step, should FastLoad go on or off? main.c does the switch itself
// (boost_set) and never boosts behind HOME.
#define NX_BOOST_TAIL_FRAMES 2 // calm steps a load boost keeps after the last load step
#define NX_BOOT_WAIT_MIN 3     // boot: no calm steps are counted in the first 3 steps,
#define NX_BOOT_WAIT_MAX 10    // nor before the boot's big step; at most 10 steps of waiting
typedef struct {
  int steps;     // steps seen
  int calm;      // calm steps in a row while boosted
  int boot_wait; // 1 at boot until the boot's big step has run (main() starts boosted)
  int boot_big;  // the boot's big step (more than 100 opens) has run
  // set by the caller (main.c):
  int game_spoke;      // the game printed an "[nx] boost" line this session
  int boost_slows_gpu; // a boost now is FastLoad (GPU 76.8 MHz), not the CPU-only one
} NxBoostRule;
enum { NX_BOOST_KEEP, NX_BOOST_ON_GAME, NX_BOOST_ON_LOAD, NX_BOOST_OFF_CALM };
void nx_boost_rule_init(NxBoostRule *r);
// boosted: the boost right now; game_boost: the game's "[nx] boost 1" holds;
// game_said_off: the game printed "[nx] boost 0" during this step; step_ms and
// opens: this step's time and new asset opens. Returns NX_BOOST_*.
int nx_boost_rule_step(NxBoostRule *r, int boosted, int game_boost, int game_said_off,
                       unsigned long long step_ms, int opens);

#endif
