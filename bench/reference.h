#ifndef SIMDFONY_REFERENCE_H
#define SIMDFONY_REFERENCE_H
#include <time.h>
#include <stdint.h>
#include <stddef.h>
static double sf_now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec * 1e-9;
}
#if defined(__x86_64__)
#include <emmintrin.h>
static __attribute__((noinline)) void sf_affine(float *x, ptrdiff_t n, float gain, float bias) {
    __m128 a = _mm_set1_ps(gain), b = _mm_set1_ps(bias);
    ptrdiff_t i = 0;
    for (; i <= n - 4; i += 4)
        _mm_storeu_ps(x + i, _mm_add_ps(_mm_mul_ps(_mm_loadu_ps(x + i), a), b));
    for (; i < n; ++i) x[i] = x[i] * gain + bias;
}

/* Separate spans, like the paired simdLoop profile. No restrict or
   alignment assumptions, even though the timed rows are disjoint. */
static __attribute__((noinline,unused)) void sf_blend(float *dst, const float *a,
        const float *b, ptrdiff_t n, float gain) {
    __m128 weight = _mm_set1_ps(gain);
    ptrdiff_t i = 0;
    for (; i <= n - 4; i += 4) {
        __m128 x = _mm_loadu_ps(a + i), y = _mm_loadu_ps(b + i);
        _mm_storeu_ps(dst + i, _mm_add_ps(_mm_mul_ps(x, weight), y));
    }
    for (; i < n; ++i) dst[i] = a[i] * gain + b[i];
}

static __attribute__((noinline)) ptrdiff_t sf_sse2(const uint8_t *p, ptrdiff_t n, uint8_t k) {
    __m128i needle = _mm_set1_epi8((char)k);
    ptrdiff_t i = 0;
    for (; i <= n-16; i += 16) {
        __m128i x = _mm_loadu_si128((const __m128i_u *)(p+i));
        unsigned m = _mm_movemask_epi8(_mm_cmpeq_epi8(x, needle));
        if (m) return i + __builtin_ctz(m);
    }
    for (; i < n; ++i) if (p[i] == k) return i;
    return -1;
}
#endif
#endif
