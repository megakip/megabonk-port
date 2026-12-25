/* util.h -- misc utility functions
 *
 * Copyright (C) 2021 fgsfds, Andy Nguyen
 *
 * This software may be modified and distributed under the terms
 * of the MIT license.  See the LICENSE file for details.
 */

#ifndef __UTIL_H__
#define __UTIL_H__

#include <stdint.h>
#include <stddef.h>

int debugPrintf(char *text, ...);
// Same, but the first `skip` bytes of the line (a time/frame prefix) are left out
// of the repeat check (each distinct line is written at most 20 times).
int debugPrintfSkip(size_t skip, char *text, ...);
// The log is buffered (util.c): debugFlush writes it to the card now,
// debugFlushIdle only when the oldest unwritten line is a second old.
void debugFlush(void);
void debugFlushIdle(void);

void cpu_boost(int on);

// main.c: ms since the zero point of boot_stats.txt, and the loader's frame
// number (the N of "[perf] stall ... @frame N"). Prefix of engine log lines.
unsigned long long nx_boot_ms(void);
int nx_frame_index(void);
// main.c: the game's "[nx] boost 1|0" (godot_shim.c log hook): FastLoad on/off.
void nx_game_boost(int on);

// the engine reads its stack-protector canary from tpidr_el0 + 0x28 (bionic).
void tls_setup_guard(void);

int ret0(void);
int retm1(void);

static inline void* armGetTlsRw(void) {
  void* ret;
  __asm__ ("mrs %x[data], s3_3_c13_c0_2" : [data] "=r" (ret));
  return ret;
}

static inline void armSetTlsRw(void *addr) {
  __asm__  ("msr s3_3_c13_c0_2, %0" : : "r"(addr));
}

static inline uint64_t umin(uint64_t a, uint64_t b) {
  return (a < b) ? a : b;
}

#endif
