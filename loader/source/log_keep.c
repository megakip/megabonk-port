/* log_keep.c -- keep the files of the last runs (debug log, boot_stats.txt) next to the new one.
 *
 * The debug log and boot_stats.txt are opened with "w" at every start, so each start used to wipe
 * the run before it [M: Switch-test 6, megakip had to copy the log after every run]. Before that
 * fopen the old file now moves one place down: name.ext -> name.1.ext -> ... -> name.LOG_KEEP.ext.
 * Plain stdio (rename/remove), so it also runs in the host test. MIT license; see LICENSE. */

#include <stdio.h>
#include <string.h>

#include "log_keep.h"

// "<stem>.<i><ext>" for "<stem><ext>" (ext = from the last '.' after the last '/', or "").
static int copy_name(char *out, size_t size, const char *path, size_t stem, int i) {
  const int n = snprintf(out, size, "%.*s.%d%s", (int)stem, path, i, path + stem);
  return n > 0 && (size_t)n < size;
}

int keep_old_copies(const char *path, int keep) {
  if (!path || !path[0] || keep < 1) return 0;
  const char *slash = strrchr(path, '/');
  const char *dot = strrchr(path, '.');
  const size_t stem = (dot && (!slash || dot > slash) && dot != path) ? (size_t)(dot - path) : strlen(path);
  char from[512], to[512];
  int moved = 0;
  // The oldest goes first: a rename onto an existing file fails on the Switch's FAT/exFAT
  // (fsFsRenameFile) and on Windows, so every target must be free before it is used.
  if (copy_name(to, sizeof(to), path, stem, keep)) remove(to);
  for (int i = keep - 1; i >= 1; i--) {
    if (!copy_name(from, sizeof(from), path, stem, i) || !copy_name(to, sizeof(to), path, stem, i + 1)) continue;
    if (rename(from, to) == 0) moved++; // a gap (no .i yet) just fails
  }
  if (copy_name(to, sizeof(to), path, stem, 1) && rename(path, to) == 0) moved++;
  return moved;
}
