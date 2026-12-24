/* Single-threaded test only. Interpose calls from Nimony code, not calls
   internal to the allocator. Count even if the block is freed immediately. */
#include <stddef.h>
static size_t calls;
size_t sf_allocations(void) { return calls; }
#define WATCH(prefix) \
extern void *__real_##prefix##malloc(size_t); \
extern void *__real_##prefix##calloc(size_t, size_t); \
extern void *__real_##prefix##realloc(void *, size_t); \
void *__wrap_##prefix##malloc(size_t n) { ++calls; return __real_##prefix##malloc(n); } \
void *__wrap_##prefix##calloc(size_t n, size_t w) { ++calls; return __real_##prefix##calloc(n,w); } \
void *__wrap_##prefix##realloc(void *p, size_t n) { ++calls; return __real_##prefix##realloc(p,n); }
WATCH(mi_)
WATCH()
