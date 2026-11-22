#ifndef LIME_SWITCH_STUBS_DLFCN_H
#define LIME_SWITCH_STUBS_DLFCN_H

// Minimal dlfcn shim for devkitA64, where there is no dynamic loader.
// Only used by code paths that would otherwise call dlopen/dlopen at all.

#ifdef __cplusplus
extern "C" {
#endif

#define RTLD_LAZY   0
#define RTLD_NOW    0
#define RTLD_GLOBAL 0
#define RTLD_LOCAL  0

static inline void* dlopen (const char* filename, int flags) {
	(void)filename;
	(void)flags;
	return (void*)1;
}

static inline void* dlsym (void* handle, const char* symbol) {
	(void)handle;
	(void)symbol;
	return 0;
}

static inline int dlclose (void* handle) {
	(void)handle;
	return 0;
}

static inline char* dlerror () {
	return 0;
}

#ifdef __cplusplus
}
#endif

#endif
