/* No bounds/alias checks or dispatch in these references. Just SSE2 full
   blocks and the same scalar remainder. Pointers may coincide. */
#ifndef SIMDFONY_TAILS_H
#define SIMDFONY_TAILS_H
#include <emmintrin.h>
#include <stddef.h>
#define SF_ROW(name, body, tail) \
static __attribute__((noinline)) void sf_##name(float *d, const float *a, \
    const float *b, const float *c, float k, ptrdiff_t n) { \
    (void)b; (void)c; (void)k; \
    ptrdiff_t i = 0; \
    for (; i <= n - 4; i += 4) _mm_storeu_ps(d+i, body); \
    for (; i < n; ++i) d[i] = tail; \
}
#define V(p) _mm_loadu_ps((p)+i)
SF_ROW(copy, V(a), a[i])
SF_ROW(add, _mm_add_ps(V(a), V(b)), a[i]+b[i])
SF_ROW(scale, _mm_mul_ps(V(a), _mm_set1_ps(k)), a[i]*k)
SF_ROW(mix, _mm_add_ps(_mm_mul_ps(V(a), _mm_set1_ps(k)), V(b)), a[i]*k+b[i])
SF_ROW(product, _mm_add_ps(_mm_mul_ps(V(a), V(b)), V(c)), a[i]*b[i]+c[i])
SF_ROW(ratio, _mm_div_ps(_mm_add_ps(V(a), V(b)), V(c)), (a[i]+b[i])/c[i])
SF_ROW(update, _mm_add_ps(V(d), _mm_mul_ps(V(a), _mm_set1_ps(k))), d[i]+a[i]*k)
#undef V
#undef SF_ROW
#endif
