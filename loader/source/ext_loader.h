/* ext_loader.h -- GDExtension libraries (.so) loaded at run time.
 * MIT license; see LICENSE. */

#ifndef __EXT_LOADER_H__
#define __EXT_LOADER_H__

#include <stddef.h>

// Memory left in the .so reserve after the engine modules (main.c).
void ext_loader_init(void *arena, size_t arena_size);

// dlopen/dlsym/dlclose/dlerror hooks for dlopen_fake & co. (egl_shim.c).
// ext_dlopen/ext_dlsym return 0 when the name/handle is not an extension (the
// caller keeps its old behaviour), 1 when they handled it; *out is then the
// handle/address, or NULL with the reason available from ext_dlerror().
int ext_dlopen(const char *filename, void **out);
int ext_dlsym(void *handle, const char *symbol, void **out);
int ext_dlclose(void *handle);
const char *ext_dlerror(void);

#endif
