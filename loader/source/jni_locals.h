/* jni_locals.h -- the fake JNI's local-reference registry, per thread (jni_locals.c).
 * MIT license; see LICENSE. */

#ifndef __JNI_LOCALS_H__
#define __JNI_LOCALS_H__

// Register a new local reference of the calling thread; returns `ref`.
void *jl_add(void *ref);
// Forget `ref` (any thread; DeleteLocalRef, NewGlobalRef). 1 = it was registered.
int jl_remove(void *ref);
// PushLocalFrame / PopLocalFrame of the calling thread. A pop frees, through
// `free_ref`, this thread's locals made since its push, except `result`; a pop
// without a push frees nothing. Returns `result`.
void jl_push_frame(void);
void *jl_pop_frame(void *result, void (*free_ref)(void *));
// For the host test: registered entries (tombstones included) and their count.
int jl_count(void);

#endif
