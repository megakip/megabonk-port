/* log_keep.h -- keep the files of the last runs (debug log, boot_stats.txt) next to the new one.
 * MIT license; see LICENSE. */

#ifndef __LOG_KEEP_H__
#define __LOG_KEEP_H__

// How many earlier runs stay on the card: megabonk_debug.1.log (the run before this one) up to
// megabonk_debug.5.log, and boot_stats.1.txt up to boot_stats.5.txt. megakip can then do several test
// runs in one session and bring the SD card to the PC once.
#define LOG_KEEP 5

// Call right before a run opens `path` with "w". "<dir>/name.ext" moves to "<dir>/name.1.ext",
// .1 to .2, ... up to .keep; the old .keep goes. A missing file or a failed rename only means that
// copy is not kept (never an abort). Returns the number of copies that moved.
int keep_old_copies(const char *path, int keep);

#endif
