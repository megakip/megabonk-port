/* jni_locals.c -- the fake JNI's local-reference registry, per thread.
 *
 * JNI local references belong to the thread that made them, and so do the
 * frames of PushLocalFrame/PopLocalFrame. The old registry (in jni_fake.c) was
 * one stack for all threads: a pop freed everything registered after the
 * matching push, also locals that another thread made in between and was still
 * using, and a pop without a push freed every local of every thread. [M] 19-10
 * (Switch test 4, "[thread]" lines): Godot's worker threads already run on cores
 * 1-2 next to the game thread on core 0 (mask 0x7), whatever thread_cores says;
 * so that could happen as soon as one of them used JNI (a directory listing
 * through the DirectoryAccessHandler, say) during a frame of another [A].
 *
 * Now each entry carries its thread and a sequence number, and a frame is a
 * sequence number on a stack of its own thread. A pop frees only that thread's
 * newer entries. Entries stay in sequence order: a removed one becomes a hole
 * (ref NULL) until a pop or a full table packs the table, so a pop starts at
 * the frame's first entry (binary search) instead of scanning all of them.
 * The thread is told apart by tpidrro_el0 (libnx armGetTls(): the kernel's TLS
 * area, one per thread). tpidr_el0 cannot: the loader points it at one shared
 * block for the engine's stack guard (util.c).
 *
 * MIT license; see LICENSE. */

#include <stdint.h>
#include <switch.h>

#include "util.h"
#include "jni_locals.h"

#define JL_MAX_LOCALS 8192 // as the old registry; beyond it a local is not registered (not freed by a pop)
#define JL_MAX_THREADS 32  // threads with an open frame at the same time
#define JL_MAX_FRAMES 32   // frames per thread; deeper ones are counted, not recorded

typedef struct { void *ref; uintptr_t owner; uint64_t seq; } JlEntry;
typedef struct { uintptr_t owner; int depth; uint64_t mark[JL_MAX_FRAMES]; } JlThread;

static JlEntry s_e[JL_MAX_LOCALS];
static int s_n;       // entries in use, holes included
static int s_live;    // entries with a ref
static uint64_t s_seq;
static JlThread s_t[JL_MAX_THREADS];
static Mutex s_lock;  // zero = unlocked
static int s_warned_full, s_warned_threads, s_warned_depth;

static uintptr_t me(void) { return (uintptr_t)armGetTls(); }

// drop the holes; keeps the order
static void pack(int from) {
  int w = from;
  for (int i = from; i < s_n; i++)
    if (s_e[i].ref) s_e[w++] = s_e[i];
  s_n = w;
}

void *jl_add(void *ref) {
  if (!ref) return ref;
  const uintptr_t t = me();
  mutexLock(&s_lock);
  if (s_n == JL_MAX_LOCALS && s_live < s_n) pack(0);
  if (s_n < JL_MAX_LOCALS) {
    s_e[s_n].ref = ref;
    s_e[s_n].owner = t;
    s_e[s_n].seq = ++s_seq;
    s_n++;
    s_live++;
  } else if (!s_warned_full) {
    s_warned_full = 1;
    debugPrintf("[jni] %d local references at once; newer ones are not registered\n", JL_MAX_LOCALS);
  }
  mutexUnlock(&s_lock);
  return ref;
}

int jl_remove(void *ref) {
  if (!ref) return 0;
  int found = 0;
  mutexLock(&s_lock);
  for (int i = s_n - 1; i >= 0; i--) { // the newest first: most deletes are of fresh locals
    if (s_e[i].ref == ref) {
      s_e[i].ref = NULL;
      s_live--;
      found = 1;
      break;
    }
  }
  while (s_n > 0 && !s_e[s_n - 1].ref) s_n--; // holes at the top go at once
  mutexUnlock(&s_lock);
  return found;
}

static JlThread *thread_slot(uintptr_t t, int make) {
  JlThread *free_slot = NULL;
  for (int i = 0; i < JL_MAX_THREADS; i++) {
    if (s_t[i].depth > 0 && s_t[i].owner == t) return &s_t[i];
    if (!free_slot && s_t[i].depth == 0) free_slot = &s_t[i];
  }
  if (!make) return NULL;
  if (free_slot) free_slot->owner = t;
  return free_slot;
}

void jl_push_frame(void) {
  const uintptr_t t = me();
  mutexLock(&s_lock);
  JlThread *s = thread_slot(t, 1);
  if (!s) {
    if (!s_warned_threads) {
      s_warned_threads = 1;
      debugPrintf("[jni] more than %d threads with a local frame; this frame frees nothing\n", JL_MAX_THREADS);
    }
  } else {
    if (s->depth < JL_MAX_FRAMES) s->mark[s->depth] = s_seq; // entries with seq > mark are this frame's
    else if (!s_warned_depth) {
      s_warned_depth = 1;
      debugPrintf("[jni] local frames deeper than %d; the deeper ones free nothing\n", JL_MAX_FRAMES);
    }
    s->depth++;
  }
  mutexUnlock(&s_lock);
}

void *jl_pop_frame(void *result, void (*free_ref)(void *)) {
  const uintptr_t t = me();
  mutexLock(&s_lock);
  JlThread *s = thread_slot(t, 0);
  if (s) { // no slot: a pop without a push (or one that found no slot) frees nothing
    s->depth--;
    if (s->depth < JL_MAX_FRAMES) {
      const uint64_t mark = s->mark[s->depth];
      int lo = 0, hi = s_n; // the first entry with seq > mark (the table is in seq order)
      while (lo < hi) {
        const int mid = lo + (hi - lo) / 2;
        if (s_e[mid].seq > mark) hi = mid; else lo = mid + 1;
      }
      int w = lo;
      for (int i = lo; i < s_n; i++) {
        JlEntry e = s_e[i];
        if (!e.ref) continue;
        if (e.owner == t && e.ref != result) { // `result` stays: it is the outer frame's now
          s_live--;
          if (free_ref) free_ref(e.ref);
          continue;
        }
        s_e[w++] = e;
      }
      s_n = w;
    }
  }
  mutexUnlock(&s_lock);
  return result;
}

int jl_count(void) {
  mutexLock(&s_lock);
  const int n = s_live;
  mutexUnlock(&s_lock);
  return n;
}
