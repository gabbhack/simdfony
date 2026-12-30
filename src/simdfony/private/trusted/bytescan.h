#ifndef SIMDFONY_V2_BYTESCAN_H
#define SIMDFONY_V2_BYTESCAN_H

/* Low-level C byte scans.
   All functions take (const uint8_t *p, size_t n) for the already-validated
   non-empty range [first, limit) and return offsets relative to p (or -1 for
   find* not found). Callers never pass n == 0 or unvalidated pointers. */

#include <stddef.h>
#include <stdint.h>
#include "probe.h"

/* =========================================================================
   x86-64: baseline SSE2 + runtime-dispatched AVX2 and AVX-512BW
   ========================================================================= */
#if defined(__x86_64__)
#include <immintrin.h>

/* --- SSE2 (16-byte blocks, baseline x86-64, zero POPCNT / zero SSSE3) --- */

static inline size_t sf_scan_until_sse2(
        const uint8_t *p, size_t n, uint8_t a, uint8_t b, uint8_t below,
        int *out_non_ascii) {
    size_t i = 0;
    int seen = 0;
#if defined(__SSE2__)
    __m128i va = _mm_set1_epi8((char)a);
    __m128i vb = _mm_set1_epi8((char)b);
    __m128i bias = _mm_set1_epi8((char)0x80u);
    __m128i vbelow_b = _mm_set1_epi8((char)(below ^ 0x80u));
    __m128i acc_high = _mm_setzero_si128();
    while (i + 16 <= n) {
        __m128i v = _mm_loadu_si128((const __m128i_u *)(p + i));
        __m128i eq_ab = _mm_or_si128(_mm_cmpeq_epi8(v, va), _mm_cmpeq_epi8(v, vb));
        __m128i lt_b = _mm_cmplt_epi8(_mm_xor_si128(v, bias), vbelow_b);
        uint32_t stops = (uint32_t)_mm_movemask_epi8(_mm_or_si128(eq_ab, lt_b));
        if (stops != 0u) {
            unsigned j = (unsigned)__builtin_ctz(stops);
            uint32_t prev_hi = (uint32_t)_mm_movemask_epi8(acc_high);
            uint32_t cur_hi = (uint32_t)_mm_movemask_epi8(v) & ((1u << j) - 1u);
            *out_non_ascii = ((prev_hi | cur_hi) != 0u) ? 1 : 0;
            return i + (size_t)j;
        }
        acc_high = _mm_or_si128(acc_high, v);
        i += 16;
    }
    if (_mm_movemask_epi8(acc_high) != 0) seen = 1;
#endif
    for (; i < n; ++i) {
        uint8_t u = p[i];
        if (u == a || u == b || u < below) {
            *out_non_ascii = seen;
            return i;
        }
        if (u >= 128u) seen = 1;
    }
    *out_non_ascii = seen;
    return n;
}

static inline ptrdiff_t sf_find_any_sse2(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    size_t i = 0;
#if defined(__SSE2__)
    if (k <= 2) {
        __m128i v0 = _mm_set1_epi8((char)keys[0]);
        __m128i v1 = _mm_set1_epi8((char)keys[k > 1 ? 1 : 0]);
        while (i + 16 <= n) {
            __m128i v = _mm_loadu_si128((const __m128i_u *)(p + i));
            __m128i m = _mm_or_si128(_mm_cmpeq_epi8(v, v0), _mm_cmpeq_epi8(v, v1));
            uint32_t bits = (uint32_t)_mm_movemask_epi8(m);
            if (bits != 0u) return (ptrdiff_t)(i + (size_t)__builtin_ctz(bits));
            i += 16;
        }
    } else if (k <= 4) {
        __m128i v0 = _mm_set1_epi8((char)keys[0]);
        __m128i v1 = _mm_set1_epi8((char)keys[1]);
        __m128i v2 = _mm_set1_epi8((char)keys[2]);
        __m128i v3 = _mm_set1_epi8((char)keys[k > 3 ? 3 : 0]);
        while (i + 16 <= n) {
            __m128i v = _mm_loadu_si128((const __m128i_u *)(p + i));
            __m128i m01 = _mm_or_si128(_mm_cmpeq_epi8(v, v0), _mm_cmpeq_epi8(v, v1));
            __m128i m23 = _mm_or_si128(_mm_cmpeq_epi8(v, v2), _mm_cmpeq_epi8(v, v3));
            uint32_t bits = (uint32_t)_mm_movemask_epi8(_mm_or_si128(m01, m23));
            if (bits != 0u) return (ptrdiff_t)(i + (size_t)__builtin_ctz(bits));
            i += 16;
        }
    } else {
        __m128i v0 = _mm_set1_epi8((char)keys[0]);
        __m128i v1 = _mm_set1_epi8((char)keys[1]);
        __m128i v2 = _mm_set1_epi8((char)keys[2]);
        __m128i v3 = _mm_set1_epi8((char)keys[3]);
        __m128i v4 = _mm_set1_epi8((char)keys[4]);
        __m128i v5 = _mm_set1_epi8((char)keys[k > 5 ? 5 : 0]);
        __m128i v6 = _mm_set1_epi8((char)keys[k > 6 ? 6 : 0]);
        __m128i v7 = _mm_set1_epi8((char)keys[k > 7 ? 7 : 0]);
        while (i + 16 <= n) {
            __m128i v = _mm_loadu_si128((const __m128i_u *)(p + i));
            __m128i m01 = _mm_or_si128(_mm_cmpeq_epi8(v, v0), _mm_cmpeq_epi8(v, v1));
            __m128i m23 = _mm_or_si128(_mm_cmpeq_epi8(v, v2), _mm_cmpeq_epi8(v, v3));
            __m128i m45 = _mm_or_si128(_mm_cmpeq_epi8(v, v4), _mm_cmpeq_epi8(v, v5));
            __m128i m67 = _mm_or_si128(_mm_cmpeq_epi8(v, v6), _mm_cmpeq_epi8(v, v7));
            __m128i m = _mm_or_si128(_mm_or_si128(m01, m23), _mm_or_si128(m45, m67));
            uint32_t bits = (uint32_t)_mm_movemask_epi8(m);
            if (bits != 0u) return (ptrdiff_t)(i + (size_t)__builtin_ctz(bits));
            i += 16;
        }
    }
#endif
    for (; i < n; ++i) {
        uint8_t u = p[i];
        for (size_t m = 0; m < k; ++m) {
            if (u == keys[m]) return (ptrdiff_t)i;
        }
    }
    return -1;
}

static inline size_t sf_skip_in_sse2(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    size_t i = 0;
#if defined(__SSE2__)
    if (k <= 2) {
        __m128i v0 = _mm_set1_epi8((char)keys[0]);
        __m128i v1 = _mm_set1_epi8((char)keys[k > 1 ? 1 : 0]);
        while (i + 16 <= n) {
            __m128i v = _mm_loadu_si128((const __m128i_u *)(p + i));
            __m128i m = _mm_or_si128(_mm_cmpeq_epi8(v, v0), _mm_cmpeq_epi8(v, v1));
            uint32_t stops = ((uint32_t)_mm_movemask_epi8(m)) ^ 0xffffu;
            if (stops != 0u) return i + (size_t)__builtin_ctz(stops);
            i += 16;
        }
    } else if (k <= 4) {
        __m128i v0 = _mm_set1_epi8((char)keys[0]);
        __m128i v1 = _mm_set1_epi8((char)keys[1]);
        __m128i v2 = _mm_set1_epi8((char)keys[2]);
        __m128i v3 = _mm_set1_epi8((char)keys[k > 3 ? 3 : 0]);
        while (i + 16 <= n) {
            __m128i v = _mm_loadu_si128((const __m128i_u *)(p + i));
            __m128i m01 = _mm_or_si128(_mm_cmpeq_epi8(v, v0), _mm_cmpeq_epi8(v, v1));
            __m128i m23 = _mm_or_si128(_mm_cmpeq_epi8(v, v2), _mm_cmpeq_epi8(v, v3));
            uint32_t stops = ((uint32_t)_mm_movemask_epi8(_mm_or_si128(m01, m23))) ^ 0xffffu;
            if (stops != 0u) return i + (size_t)__builtin_ctz(stops);
            i += 16;
        }
    } else {
        __m128i v0 = _mm_set1_epi8((char)keys[0]);
        __m128i v1 = _mm_set1_epi8((char)keys[1]);
        __m128i v2 = _mm_set1_epi8((char)keys[2]);
        __m128i v3 = _mm_set1_epi8((char)keys[3]);
        __m128i v4 = _mm_set1_epi8((char)keys[4]);
        __m128i v5 = _mm_set1_epi8((char)keys[k > 5 ? 5 : 0]);
        __m128i v6 = _mm_set1_epi8((char)keys[k > 6 ? 6 : 0]);
        __m128i v7 = _mm_set1_epi8((char)keys[k > 7 ? 7 : 0]);
        while (i + 16 <= n) {
            __m128i v = _mm_loadu_si128((const __m128i_u *)(p + i));
            __m128i m01 = _mm_or_si128(_mm_cmpeq_epi8(v, v0), _mm_cmpeq_epi8(v, v1));
            __m128i m23 = _mm_or_si128(_mm_cmpeq_epi8(v, v2), _mm_cmpeq_epi8(v, v3));
            __m128i m45 = _mm_or_si128(_mm_cmpeq_epi8(v, v4), _mm_cmpeq_epi8(v, v5));
            __m128i m67 = _mm_or_si128(_mm_cmpeq_epi8(v, v6), _mm_cmpeq_epi8(v, v7));
            __m128i m = _mm_or_si128(_mm_or_si128(m01, m23), _mm_or_si128(m45, m67));
            uint32_t stops = ((uint32_t)_mm_movemask_epi8(m)) ^ 0xffffu;
            if (stops != 0u) return i + (size_t)__builtin_ctz(stops);
            i += 16;
        }
    }
#endif
    for (; i < n; ++i) {
        uint8_t u = p[i];
        int found = 0;
        for (size_t m = 0; m < k; ++m) {
            if (u == keys[m]) { found = 1; break; }
        }
        if (!found) return i;
    }
    return n;
}

static inline size_t sf_skip_range_sse2(
        const uint8_t *p, size_t n, uint8_t lo, uint8_t hi) {
    size_t i = 0;
#if defined(__SSE2__)
    uint8_t span = (uint8_t)(hi - lo);
    __m128i vlo = _mm_set1_epi8((char)lo);
    __m128i bias = _mm_set1_epi8((char)0x80u);
    __m128i vspan_b = _mm_set1_epi8((char)(span ^ 0x80u));
    while (i + 16 <= n) {
        __m128i v = _mm_loadu_si128((const __m128i_u *)(p + i));
        __m128i shifted = _mm_sub_epi8(v, vlo);
        __m128i out = _mm_cmpgt_epi8(_mm_xor_si128(shifted, bias), vspan_b);
        uint32_t stops = (uint32_t)_mm_movemask_epi8(out);
        if (stops != 0u) return i + (size_t)__builtin_ctz(stops);
        i += 16;
    }
#endif
    for (; i < n; ++i) {
        if (p[i] < lo || p[i] > hi) return i;
    }
    return n;
}

static inline ptrdiff_t sf_find_byte_sse2(const uint8_t *p, size_t n, uint8_t k) {
    size_t i = 0;
#if defined(__SSE2__)
    __m128i vk = _mm_set1_epi8((char)k);
    while (i + 16 <= n) {
        __m128i v = _mm_loadu_si128((const __m128i_u *)(p + i));
        uint32_t bits = (uint32_t)_mm_movemask_epi8(_mm_cmpeq_epi8(v, vk));
        if (bits != 0u) return (ptrdiff_t)(i + (size_t)__builtin_ctz(bits));
        i += 16;
    }
#endif
    for (; i < n; ++i) {
        if (p[i] == k) return (ptrdiff_t)i;
    }
    return -1;
}

static inline size_t sf_count_byte_sse2(const uint8_t *p, size_t n, uint8_t k) {
    size_t i = 0;
    size_t total = 0;
#if defined(__SSE2__)
    __m128i vk = _mm_set1_epi8((char)k);
    __m128i zero = _mm_setzero_si128();
    while (i + 16 <= n) {
        size_t blocks = (n - i) / 16;
        if (blocks > 255) blocks = 255;
        __m128i acc = zero;
        for (size_t b = 0; b < blocks; ++b) {
            __m128i v = _mm_loadu_si128((const __m128i_u *)(p + i));
            acc = _mm_sub_epi8(acc, _mm_cmpeq_epi8(v, vk));
            i += 16;
        }
        __m128i sad = _mm_sad_epu8(acc, zero);
        total += (size_t)(uint64_t)_mm_cvtsi128_si64(sad);
        total += (size_t)(uint64_t)_mm_cvtsi128_si64(_mm_srli_si128(sad, 8));
    }
#endif
    for (; i < n; ++i) {
        if (p[i] == k) ++total;
    }
    return total;
}

static inline int sf_is_ascii_sse2(const uint8_t *p, size_t n) {
    size_t i = 0;
#if defined(__SSE2__)
    while (i + 16 <= n) {
        __m128i v = _mm_loadu_si128((const __m128i_u *)(p + i));
        if (_mm_movemask_epi8(v) != 0) return 0;
        i += 16;
    }
#endif
    for (; i < n; ++i) {
        if (p[i] >= 128u) return 0;
    }
    return 1;
}

/* --- AVX2 (32-byte blocks, runtime dispatched) --- */

static __attribute__((target(SF_TARGET_MID), noinline, unused))
size_t sf_scan_until_avx2(
        const uint8_t *p, size_t n, uint8_t a, uint8_t b, uint8_t below,
        int *out_non_ascii) {
    size_t i = 0;
    if (n < 32) return sf_scan_until_sse2(p, n, a, b, below, out_non_ascii);
    __m256i va = _mm256_set1_epi8((char)a);
    __m256i vb = _mm256_set1_epi8((char)b);
    __m256i bias = _mm256_set1_epi8((char)0x80u);
    __m256i vbelow_b = _mm256_set1_epi8((char)(below ^ 0x80u));
    __m256i acc_high = _mm256_setzero_si256();
    /* Skip four blocks at once. On a hit, locate the first stop in order below. */
    while (i + 128 <= n) {
        __m256i x0 = _mm256_loadu_si256((const __m256i_u *)(p + i));
        __m256i x1 = _mm256_loadu_si256((const __m256i_u *)(p + i + 32));
        __m256i x2 = _mm256_loadu_si256((const __m256i_u *)(p + i + 64));
        __m256i x3 = _mm256_loadu_si256((const __m256i_u *)(p + i + 96));
        __m256i lo = _mm256_min_epu8(_mm256_min_epu8(x0, x1), _mm256_min_epu8(x2, x3));
        __m256i lt = _mm256_cmpgt_epi8(vbelow_b, _mm256_xor_si256(lo, bias));
        __m256i e0 = _mm256_or_si256(_mm256_cmpeq_epi8(x0, va), _mm256_cmpeq_epi8(x0, vb));
        __m256i e1 = _mm256_or_si256(_mm256_cmpeq_epi8(x1, va), _mm256_cmpeq_epi8(x1, vb));
        __m256i e2 = _mm256_or_si256(_mm256_cmpeq_epi8(x2, va), _mm256_cmpeq_epi8(x2, vb));
        __m256i e3 = _mm256_or_si256(_mm256_cmpeq_epi8(x3, va), _mm256_cmpeq_epi8(x3, vb));
        __m256i eq = _mm256_or_si256(_mm256_or_si256(e0, e1), _mm256_or_si256(e2, e3));
        if (_mm256_movemask_epi8(_mm256_or_si256(lt, eq))) break;
        __m256i high = _mm256_or_si256(_mm256_or_si256(x0, x1), _mm256_or_si256(x2, x3));
        acc_high = _mm256_or_si256(acc_high, high);
        i += 128;
    }
    while (i < n) {
        /* Overlap only stop-free bytes. Repeating their high bits cannot change OR. */
        if (i > n - 32) i = n - 32;
        __m256i v = _mm256_loadu_si256((const __m256i_u *)(p + i));
        __m256i eq_ab = _mm256_or_si256(_mm256_cmpeq_epi8(v, va), _mm256_cmpeq_epi8(v, vb));
        /* AVX2 has cmpgt, not cmplt: (v ^ 0x80) < (below ^ 0x80) iff (below ^ 0x80) > (v ^ 0x80) */
        __m256i lt_b = _mm256_cmpgt_epi8(vbelow_b, _mm256_xor_si256(v, bias));
        uint32_t stops = (uint32_t)_mm256_movemask_epi8(_mm256_or_si256(eq_ab, lt_b));
        if (stops != 0u) {
            unsigned j = (unsigned)__builtin_ctz(stops);
            uint32_t prev_hi = (uint32_t)_mm256_movemask_epi8(acc_high);
            uint32_t before = (uint32_t)((UINT64_C(1) << j) - UINT64_C(1));
            uint32_t cur_hi = (uint32_t)_mm256_movemask_epi8(v) & before;
            *out_non_ascii = ((prev_hi | cur_hi) != 0u) ? 1 : 0;
            return i + (size_t)j;
        }
        acc_high = _mm256_or_si256(acc_high, v);
        i += 32;
    }
    *out_non_ascii = _mm256_movemask_epi8(acc_high) != 0;
    return n;
}

static __attribute__((target(SF_TARGET_MID), noinline, unused))
ptrdiff_t sf_find_any_avx2(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    size_t i = 0;
    if (k <= 2) {
        __m256i v0 = _mm256_set1_epi8((char)keys[0]);
        __m256i v1 = _mm256_set1_epi8((char)keys[k > 1 ? 1 : 0]);
        while (i + 32 <= n) {
            __m256i v = _mm256_loadu_si256((const __m256i_u *)(p + i));
            __m256i m = _mm256_or_si256(_mm256_cmpeq_epi8(v, v0), _mm256_cmpeq_epi8(v, v1));
            uint32_t bits = (uint32_t)_mm256_movemask_epi8(m);
            if (bits != 0u) return (ptrdiff_t)(i + (size_t)__builtin_ctz(bits));
            i += 32;
        }
    } else if (k <= 4) {
        __m256i v0 = _mm256_set1_epi8((char)keys[0]);
        __m256i v1 = _mm256_set1_epi8((char)keys[1]);
        __m256i v2 = _mm256_set1_epi8((char)keys[2]);
        __m256i v3 = _mm256_set1_epi8((char)keys[k > 3 ? 3 : 0]);
        while (i + 32 <= n) {
            __m256i v = _mm256_loadu_si256((const __m256i_u *)(p + i));
            __m256i m01 = _mm256_or_si256(_mm256_cmpeq_epi8(v, v0), _mm256_cmpeq_epi8(v, v1));
            __m256i m23 = _mm256_or_si256(_mm256_cmpeq_epi8(v, v2), _mm256_cmpeq_epi8(v, v3));
            uint32_t bits = (uint32_t)_mm256_movemask_epi8(_mm256_or_si256(m01, m23));
            if (bits != 0u) return (ptrdiff_t)(i + (size_t)__builtin_ctz(bits));
            i += 32;
        }
    } else {
        __m256i v0 = _mm256_set1_epi8((char)keys[0]);
        __m256i v1 = _mm256_set1_epi8((char)keys[1]);
        __m256i v2 = _mm256_set1_epi8((char)keys[2]);
        __m256i v3 = _mm256_set1_epi8((char)keys[3]);
        __m256i v4 = _mm256_set1_epi8((char)keys[4]);
        __m256i v5 = _mm256_set1_epi8((char)keys[k > 5 ? 5 : 0]);
        __m256i v6 = _mm256_set1_epi8((char)keys[k > 6 ? 6 : 0]);
        __m256i v7 = _mm256_set1_epi8((char)keys[k > 7 ? 7 : 0]);
        while (i + 32 <= n) {
            __m256i v = _mm256_loadu_si256((const __m256i_u *)(p + i));
            __m256i m01 = _mm256_or_si256(_mm256_cmpeq_epi8(v, v0), _mm256_cmpeq_epi8(v, v1));
            __m256i m23 = _mm256_or_si256(_mm256_cmpeq_epi8(v, v2), _mm256_cmpeq_epi8(v, v3));
            __m256i m45 = _mm256_or_si256(_mm256_cmpeq_epi8(v, v4), _mm256_cmpeq_epi8(v, v5));
            __m256i m67 = _mm256_or_si256(_mm256_cmpeq_epi8(v, v6), _mm256_cmpeq_epi8(v, v7));
            __m256i m = _mm256_or_si256(_mm256_or_si256(m01, m23), _mm256_or_si256(m45, m67));
            uint32_t bits = (uint32_t)_mm256_movemask_epi8(m);
            if (bits != 0u) return (ptrdiff_t)(i + (size_t)__builtin_ctz(bits));
            i += 32;
        }
    }
    for (; i < n; ++i) {
        uint8_t u = p[i];
        for (size_t m = 0; m < k; ++m) {
            if (u == keys[m]) return (ptrdiff_t)i;
        }
    }
    return -1;
}

static __attribute__((target(SF_TARGET_MID), noinline, unused))
size_t sf_skip_in_avx2(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    size_t i = 0;
    if (k <= 2) {
        __m256i v0 = _mm256_set1_epi8((char)keys[0]);
        __m256i v1 = _mm256_set1_epi8((char)keys[k > 1 ? 1 : 0]);
        while (i + 32 <= n) {
            __m256i v = _mm256_loadu_si256((const __m256i_u *)(p + i));
            __m256i m = _mm256_or_si256(_mm256_cmpeq_epi8(v, v0), _mm256_cmpeq_epi8(v, v1));
            uint32_t stops = ~(uint32_t)_mm256_movemask_epi8(m);
            if (stops != 0u) return i + (size_t)__builtin_ctz(stops);
            i += 32;
        }
    } else if (k <= 4) {
        __m256i v0 = _mm256_set1_epi8((char)keys[0]);
        __m256i v1 = _mm256_set1_epi8((char)keys[1]);
        __m256i v2 = _mm256_set1_epi8((char)keys[2]);
        __m256i v3 = _mm256_set1_epi8((char)keys[k > 3 ? 3 : 0]);
        while (i + 32 <= n) {
            __m256i v = _mm256_loadu_si256((const __m256i_u *)(p + i));
            __m256i m01 = _mm256_or_si256(_mm256_cmpeq_epi8(v, v0), _mm256_cmpeq_epi8(v, v1));
            __m256i m23 = _mm256_or_si256(_mm256_cmpeq_epi8(v, v2), _mm256_cmpeq_epi8(v, v3));
            uint32_t stops = ~(uint32_t)_mm256_movemask_epi8(_mm256_or_si256(m01, m23));
            if (stops != 0u) return i + (size_t)__builtin_ctz(stops);
            i += 32;
        }
    } else {
        __m256i v0 = _mm256_set1_epi8((char)keys[0]);
        __m256i v1 = _mm256_set1_epi8((char)keys[1]);
        __m256i v2 = _mm256_set1_epi8((char)keys[2]);
        __m256i v3 = _mm256_set1_epi8((char)keys[3]);
        __m256i v4 = _mm256_set1_epi8((char)keys[4]);
        __m256i v5 = _mm256_set1_epi8((char)keys[k > 5 ? 5 : 0]);
        __m256i v6 = _mm256_set1_epi8((char)keys[k > 6 ? 6 : 0]);
        __m256i v7 = _mm256_set1_epi8((char)keys[k > 7 ? 7 : 0]);
        while (i + 32 <= n) {
            __m256i v = _mm256_loadu_si256((const __m256i_u *)(p + i));
            __m256i m01 = _mm256_or_si256(_mm256_cmpeq_epi8(v, v0), _mm256_cmpeq_epi8(v, v1));
            __m256i m23 = _mm256_or_si256(_mm256_cmpeq_epi8(v, v2), _mm256_cmpeq_epi8(v, v3));
            __m256i m45 = _mm256_or_si256(_mm256_cmpeq_epi8(v, v4), _mm256_cmpeq_epi8(v, v5));
            __m256i m67 = _mm256_or_si256(_mm256_cmpeq_epi8(v, v6), _mm256_cmpeq_epi8(v, v7));
            __m256i m = _mm256_or_si256(_mm256_or_si256(m01, m23), _mm256_or_si256(m45, m67));
            uint32_t stops = ~(uint32_t)_mm256_movemask_epi8(m);
            if (stops != 0u) return i + (size_t)__builtin_ctz(stops);
            i += 32;
        }
    }
    for (; i < n; ++i) {
        uint8_t u = p[i];
        int found = 0;
        for (size_t m = 0; m < k; ++m) {
            if (u == keys[m]) { found = 1; break; }
        }
        if (!found) return i;
    }
    return n;
}

static __attribute__((target(SF_TARGET_MID), noinline, unused))
size_t sf_skip_range_avx2(const uint8_t *p, size_t n, uint8_t lo, uint8_t hi) {
    size_t i = 0;
    uint8_t span = (uint8_t)(hi - lo);
    __m256i vlo = _mm256_set1_epi8((char)lo);
    __m256i bias = _mm256_set1_epi8((char)0x80u);
    __m256i vspan_b = _mm256_set1_epi8((char)(span ^ 0x80u));
    while (i + 32 <= n) {
        __m256i v = _mm256_loadu_si256((const __m256i_u *)(p + i));
        __m256i shifted = _mm256_sub_epi8(v, vlo);
        __m256i out = _mm256_cmpgt_epi8(_mm256_xor_si256(shifted, bias), vspan_b);
        uint32_t stops = (uint32_t)_mm256_movemask_epi8(out);
        if (stops != 0u) return i + (size_t)__builtin_ctz(stops);
        i += 32;
    }
    for (; i < n; ++i) {
        if (p[i] < lo || p[i] > hi) return i;
    }
    return n;
}

static __attribute__((target(SF_TARGET_MID), noinline, unused))
ptrdiff_t sf_find_byte_avx2(const uint8_t *p, size_t n, uint8_t k) {
    size_t i = 0;
    __m256i vk = _mm256_set1_epi8((char)k);
    while (i + 32 <= n) {
        __m256i v = _mm256_loadu_si256((const __m256i_u *)(p + i));
        uint32_t bits = (uint32_t)_mm256_movemask_epi8(_mm256_cmpeq_epi8(v, vk));
        if (bits != 0u) return (ptrdiff_t)(i + (size_t)__builtin_ctz(bits));
        i += 32;
    }
    for (; i < n; ++i) {
        if (p[i] == k) return (ptrdiff_t)i;
    }
    return -1;
}

static __attribute__((target(SF_TARGET_MID), noinline, unused))
size_t sf_count_byte_avx2(const uint8_t *p, size_t n, uint8_t k) {
    size_t i = 0;
    size_t total = 0;
    __m256i vk = _mm256_set1_epi8((char)k);
    __m256i zero = _mm256_setzero_si256();
    while (i + 32 <= n) {
        size_t blocks = (n - i) / 32;
        if (blocks > 255) blocks = 255;
        __m256i acc = zero;
        for (size_t b = 0; b < blocks; ++b) {
            __m256i v = _mm256_loadu_si256((const __m256i_u *)(p + i));
            acc = _mm256_sub_epi8(acc, _mm256_cmpeq_epi8(v, vk));
            i += 32;
        }
        __m256i sad = _mm256_sad_epu8(acc, zero);
        __m128i lo = _mm256_castsi256_si128(sad);
        __m128i hi = _mm256_extracti128_si256(sad, 1);
        __m128i sum = _mm_add_epi64(lo, hi);
        total += (size_t)(uint64_t)_mm_cvtsi128_si64(sum);
        total += (size_t)(uint64_t)_mm_cvtsi128_si64(_mm_srli_si128(sum, 8));
    }
    for (; i < n; ++i) {
        if (p[i] == k) ++total;
    }
    return total;
}

static __attribute__((target(SF_TARGET_MID), noinline, unused))
int sf_is_ascii_avx2(const uint8_t *p, size_t n) {
    size_t i = 0;
    while (i + 32 <= n) {
        __m256i v = _mm256_loadu_si256((const __m256i_u *)(p + i));
        if (_mm256_movemask_epi8(v) != 0) return 0;
        i += 32;
    }
    for (; i < n; ++i) {
        if (p[i] >= 128u) return 0;
    }
    return 1;
}

/* --- AVX-512BW (64-byte blocks, runtime dispatched, no VBMI2 needed) --- */

static __attribute__((target(SF_TARGET_WIDE), noinline, unused))
size_t sf_scan_until_avx512(
        const uint8_t *p, size_t n, uint8_t a, uint8_t b, uint8_t below,
        int *out_non_ascii) {
    size_t i = 0;
    if (n < 64) return sf_scan_until_sse2(p, n, a, b, below, out_non_ascii);
    __m512i va = _mm512_set1_epi8((char)a);
    __m512i vb = _mm512_set1_epi8((char)b);
    __m512i vbelow = _mm512_set1_epi8((char)below);
    __m512i acc_high = _mm512_setzero_si512();
    while (i < n) {
        /* Overlap only stop-free bytes. Repeating their high bits cannot change OR. */
        if (i > n - 64) i = n - 64;
        __m512i v = _mm512_loadu_si512(p + i);
        __mmask64 stops = _mm512_cmpeq_epi8_mask(v, va) |
                          _mm512_cmpeq_epi8_mask(v, vb) |
                          _mm512_cmplt_epu8_mask(v, vbelow);
        if (stops != 0u) {
            unsigned j = (unsigned)__builtin_ctzll((uint64_t)stops);
            uint64_t prev_hi = (uint64_t)_mm512_movepi8_mask(acc_high);
            uint64_t before = (UINT64_C(1) << j) - UINT64_C(1);
            uint64_t cur_hi = (uint64_t)_mm512_movepi8_mask(v) & before;
            *out_non_ascii = ((prev_hi | cur_hi) != 0u) ? 1 : 0;
            return i + (size_t)j;
        }
        acc_high = _mm512_or_si512(acc_high, v);
        i += 64;
    }
    *out_non_ascii = _mm512_movepi8_mask(acc_high) != 0;
    return n;
}

static __attribute__((target(SF_TARGET_WIDE), noinline, unused))
ptrdiff_t sf_find_any_avx512(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    size_t i = 0;
    if (k <= 2) {
        __m512i v0 = _mm512_set1_epi8((char)keys[0]);
        __m512i v1 = _mm512_set1_epi8((char)keys[k > 1 ? 1 : 0]);
        while (i + 64 <= n) {
            __m512i v = _mm512_loadu_si512(p + i);
            uint64_t bits = (uint64_t)(_mm512_cmpeq_epi8_mask(v, v0) |
                                       _mm512_cmpeq_epi8_mask(v, v1));
            if (bits != 0u) return (ptrdiff_t)(i + (size_t)__builtin_ctzll(bits));
            i += 64;
        }
    } else if (k <= 4) {
        __m512i v0 = _mm512_set1_epi8((char)keys[0]);
        __m512i v1 = _mm512_set1_epi8((char)keys[1]);
        __m512i v2 = _mm512_set1_epi8((char)keys[2]);
        __m512i v3 = _mm512_set1_epi8((char)keys[k > 3 ? 3 : 0]);
        while (i + 64 <= n) {
            __m512i v = _mm512_loadu_si512(p + i);
            uint64_t bits = (uint64_t)(_mm512_cmpeq_epi8_mask(v, v0) |
                                       _mm512_cmpeq_epi8_mask(v, v1) |
                                       _mm512_cmpeq_epi8_mask(v, v2) |
                                       _mm512_cmpeq_epi8_mask(v, v3));
            if (bits != 0u) return (ptrdiff_t)(i + (size_t)__builtin_ctzll(bits));
            i += 64;
        }
    } else {
        __m512i v0 = _mm512_set1_epi8((char)keys[0]);
        __m512i v1 = _mm512_set1_epi8((char)keys[1]);
        __m512i v2 = _mm512_set1_epi8((char)keys[2]);
        __m512i v3 = _mm512_set1_epi8((char)keys[3]);
        __m512i v4 = _mm512_set1_epi8((char)keys[4]);
        __m512i v5 = _mm512_set1_epi8((char)keys[k > 5 ? 5 : 0]);
        __m512i v6 = _mm512_set1_epi8((char)keys[k > 6 ? 6 : 0]);
        __m512i v7 = _mm512_set1_epi8((char)keys[k > 7 ? 7 : 0]);
        while (i + 64 <= n) {
            __m512i v = _mm512_loadu_si512(p + i);
            uint64_t bits = (uint64_t)(_mm512_cmpeq_epi8_mask(v, v0) |
                                       _mm512_cmpeq_epi8_mask(v, v1) |
                                       _mm512_cmpeq_epi8_mask(v, v2) |
                                       _mm512_cmpeq_epi8_mask(v, v3) |
                                       _mm512_cmpeq_epi8_mask(v, v4) |
                                       _mm512_cmpeq_epi8_mask(v, v5) |
                                       _mm512_cmpeq_epi8_mask(v, v6) |
                                       _mm512_cmpeq_epi8_mask(v, v7));
            if (bits != 0u) return (ptrdiff_t)(i + (size_t)__builtin_ctzll(bits));
            i += 64;
        }
    }
    for (; i < n; ++i) {
        uint8_t u = p[i];
        for (size_t m = 0; m < k; ++m) {
            if (u == keys[m]) return (ptrdiff_t)i;
        }
    }
    return -1;
}

static __attribute__((target(SF_TARGET_WIDE), noinline, unused))
size_t sf_skip_in_avx512(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    size_t i = 0;
    if (k <= 2) {
        __m512i v0 = _mm512_set1_epi8((char)keys[0]);
        __m512i v1 = _mm512_set1_epi8((char)keys[k > 1 ? 1 : 0]);
        while (i + 64 <= n) {
            __m512i v = _mm512_loadu_si512(p + i);
            uint64_t stops = ~(uint64_t)(_mm512_cmpeq_epi8_mask(v, v0) |
                                         _mm512_cmpeq_epi8_mask(v, v1));
            if (stops != 0u) return i + (size_t)__builtin_ctzll(stops);
            i += 64;
        }
    } else if (k <= 4) {
        __m512i v0 = _mm512_set1_epi8((char)keys[0]);
        __m512i v1 = _mm512_set1_epi8((char)keys[1]);
        __m512i v2 = _mm512_set1_epi8((char)keys[2]);
        __m512i v3 = _mm512_set1_epi8((char)keys[k > 3 ? 3 : 0]);
        while (i + 64 <= n) {
            __m512i v = _mm512_loadu_si512(p + i);
            uint64_t stops = ~(uint64_t)(_mm512_cmpeq_epi8_mask(v, v0) |
                                         _mm512_cmpeq_epi8_mask(v, v1) |
                                         _mm512_cmpeq_epi8_mask(v, v2) |
                                         _mm512_cmpeq_epi8_mask(v, v3));
            if (stops != 0u) return i + (size_t)__builtin_ctzll(stops);
            i += 64;
        }
    } else {
        __m512i v0 = _mm512_set1_epi8((char)keys[0]);
        __m512i v1 = _mm512_set1_epi8((char)keys[1]);
        __m512i v2 = _mm512_set1_epi8((char)keys[2]);
        __m512i v3 = _mm512_set1_epi8((char)keys[3]);
        __m512i v4 = _mm512_set1_epi8((char)keys[4]);
        __m512i v5 = _mm512_set1_epi8((char)keys[k > 5 ? 5 : 0]);
        __m512i v6 = _mm512_set1_epi8((char)keys[k > 6 ? 6 : 0]);
        __m512i v7 = _mm512_set1_epi8((char)keys[k > 7 ? 7 : 0]);
        while (i + 64 <= n) {
            __m512i v = _mm512_loadu_si512(p + i);
            uint64_t stops = ~(uint64_t)(_mm512_cmpeq_epi8_mask(v, v0) |
                                         _mm512_cmpeq_epi8_mask(v, v1) |
                                         _mm512_cmpeq_epi8_mask(v, v2) |
                                         _mm512_cmpeq_epi8_mask(v, v3) |
                                         _mm512_cmpeq_epi8_mask(v, v4) |
                                         _mm512_cmpeq_epi8_mask(v, v5) |
                                         _mm512_cmpeq_epi8_mask(v, v6) |
                                         _mm512_cmpeq_epi8_mask(v, v7));
            if (stops != 0u) return i + (size_t)__builtin_ctzll(stops);
            i += 64;
        }
    }
    for (; i < n; ++i) {
        uint8_t u = p[i];
        int found = 0;
        for (size_t m = 0; m < k; ++m) {
            if (u == keys[m]) { found = 1; break; }
        }
        if (!found) return i;
    }
    return n;
}

static __attribute__((target(SF_TARGET_WIDE), noinline, unused))
size_t sf_skip_range_avx512(const uint8_t *p, size_t n, uint8_t lo, uint8_t hi) {
    size_t i = 0;
    uint8_t span = (uint8_t)(hi - lo);
    __m512i vlo = _mm512_set1_epi8((char)lo);
    __m512i vspan = _mm512_set1_epi8((char)span);
    while (i + 64 <= n) {
        __m512i v = _mm512_loadu_si512(p + i);
        uint64_t stops = (uint64_t)_mm512_cmpgt_epu8_mask(_mm512_sub_epi8(v, vlo), vspan);
        if (stops != 0u) return i + (size_t)__builtin_ctzll(stops);
        i += 64;
    }
    for (; i < n; ++i) {
        if (p[i] < lo || p[i] > hi) return i;
    }
    return n;
}

static __attribute__((target(SF_TARGET_WIDE), noinline, unused))
ptrdiff_t sf_find_byte_avx512(const uint8_t *p, size_t n, uint8_t k) {
    size_t i = 0;
    __m512i vk = _mm512_set1_epi8((char)k);
    while (i + 64 <= n) {
        __m512i v = _mm512_loadu_si512(p + i);
        uint64_t bits = (uint64_t)_mm512_cmpeq_epi8_mask(v, vk);
        if (bits != 0u) return (ptrdiff_t)(i + (size_t)__builtin_ctzll(bits));
        i += 64;
    }
    for (; i < n; ++i) {
        if (p[i] == k) return (ptrdiff_t)i;
    }
    return -1;
}

static __attribute__((target(SF_TARGET_WIDE), noinline, unused))
size_t sf_count_byte_avx512(const uint8_t *p, size_t n, uint8_t k) {
    size_t i = 0;
    size_t total = 0;
    __m512i vk = _mm512_set1_epi8((char)k);
    while (i + 64 <= n) {
        __m512i v = _mm512_loadu_si512(p + i);
        total += (size_t)__builtin_popcountll((uint64_t)_mm512_cmpeq_epi8_mask(v, vk));
        i += 64;
    }
    for (; i < n; ++i) {
        if (p[i] == k) ++total;
    }
    return total;
}

static __attribute__((target(SF_TARGET_WIDE), noinline, unused))
int sf_is_ascii_avx512(const uint8_t *p, size_t n) {
    size_t i = 0;
    while (i + 64 <= n) {
        __m512i v = _mm512_loadu_si512(p + i);
        if (_mm512_movepi8_mask(v) != 0) return 0;
        i += 64;
    }
    for (; i < n; ++i) {
        if (p[i] >= 128u) return 0;
    }
    return 1;
}

/* =========================================================================
   Arm64: baseline NEON + optional Linux SVE
   ========================================================================= */
#elif defined(__aarch64__)

#if defined(__ARM_NEON) || defined(__ARM_NEON__)
#include <arm_neon.h>

static inline uint32_t sf_neon_movemask(uint8x16_t m) {
    static const uint8_t weights[16] = {1,2,4,8,16,32,64,128,1,2,4,8,16,32,64,128};
    uint8x16_t masked = vandq_u8(m, vld1q_u8(weights));
    uint32_t lo = (uint32_t)vaddv_u8(vget_low_u8(masked));
    uint32_t hi = (uint32_t)vaddv_u8(vget_high_u8(masked));
    return lo | (hi << 8);
}

static inline size_t sf_scan_until_neon(
        const uint8_t *p, size_t n, uint8_t a, uint8_t b, uint8_t below,
        int *out_non_ascii) {
    size_t i = 0;
    int seen = 0;
    uint8x16_t va = vdupq_n_u8(a);
    uint8x16_t vb = vdupq_n_u8(b);
    uint8x16_t vbelow = vdupq_n_u8(below);
    uint8x16_t v128 = vdupq_n_u8(128u);
    uint8x16_t acc_high = vdupq_n_u8(0u);
    while (i + 16 <= n) {
        uint8x16_t v = vld1q_u8(p + i);
        uint8x16_t stops = vorrq_u8(vorrq_u8(vceqq_u8(v, va), vceqq_u8(v, vb)),
                                    vcltq_u8(v, vbelow));
        if (vmaxvq_u8(stops) != 0u) {
            uint32_t smask = sf_neon_movemask(stops);
            unsigned j = (unsigned)__builtin_ctz(smask);
            int prev_hi = (vmaxvq_u8(acc_high) >= 128u) ? 1 : 0;
            uint32_t cur_hi = sf_neon_movemask(vcgeq_u8(v, v128)) & ((1u << j) - 1u);
            *out_non_ascii = (prev_hi || cur_hi != 0u) ? 1 : 0;
            return i + (size_t)j;
        }
        acc_high = vorrq_u8(acc_high, v);
        i += 16;
    }
    if (vmaxvq_u8(acc_high) >= 128u) seen = 1;
    for (; i < n; ++i) {
        uint8_t u = p[i];
        if (u == a || u == b || u < below) {
            *out_non_ascii = seen;
            return i;
        }
        if (u >= 128u) seen = 1;
    }
    *out_non_ascii = seen;
    return n;
}

static inline ptrdiff_t sf_find_any_neon(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    size_t i = 0;
    uint8x16_t vk[8];
    for (size_t m = 0; m < 8; ++m) vk[m] = vdupq_n_u8(keys[m < k ? m : 0]);
    if (k <= 2) {
        while (i + 16 <= n) {
            uint8x16_t v = vld1q_u8(p + i);
            uint8x16_t hit = vorrq_u8(vceqq_u8(v, vk[0]), vceqq_u8(v, vk[1]));
            if (vmaxvq_u8(hit) != 0u) {
                return (ptrdiff_t)(i + (size_t)__builtin_ctz(sf_neon_movemask(hit)));
            }
            i += 16;
        }
    } else if (k <= 4) {
        while (i + 16 <= n) {
            uint8x16_t v = vld1q_u8(p + i);
            uint8x16_t h01 = vorrq_u8(vceqq_u8(v, vk[0]), vceqq_u8(v, vk[1]));
            uint8x16_t h23 = vorrq_u8(vceqq_u8(v, vk[2]), vceqq_u8(v, vk[3]));
            uint8x16_t hit = vorrq_u8(h01, h23);
            if (vmaxvq_u8(hit) != 0u) {
                return (ptrdiff_t)(i + (size_t)__builtin_ctz(sf_neon_movemask(hit)));
            }
            i += 16;
        }
    } else {
        while (i + 16 <= n) {
            uint8x16_t v = vld1q_u8(p + i);
            uint8x16_t h01 = vorrq_u8(vceqq_u8(v, vk[0]), vceqq_u8(v, vk[1]));
            uint8x16_t h23 = vorrq_u8(vceqq_u8(v, vk[2]), vceqq_u8(v, vk[3]));
            uint8x16_t h45 = vorrq_u8(vceqq_u8(v, vk[4]), vceqq_u8(v, vk[5]));
            uint8x16_t h67 = vorrq_u8(vceqq_u8(v, vk[6]), vceqq_u8(v, vk[7]));
            uint8x16_t hit = vorrq_u8(vorrq_u8(h01, h23), vorrq_u8(h45, h67));
            if (vmaxvq_u8(hit) != 0u) {
                return (ptrdiff_t)(i + (size_t)__builtin_ctz(sf_neon_movemask(hit)));
            }
            i += 16;
        }
    }
    for (; i < n; ++i) {
        uint8_t u = p[i];
        for (size_t m = 0; m < k; ++m) {
            if (u == keys[m]) return (ptrdiff_t)i;
        }
    }
    return -1;
}

static inline size_t sf_skip_in_neon(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    size_t i = 0;
    uint8x16_t vk[8];
    for (size_t m = 0; m < 8; ++m) vk[m] = vdupq_n_u8(keys[m < k ? m : 0]);
    if (k <= 2) {
        while (i + 16 <= n) {
            uint8x16_t v = vld1q_u8(p + i);
            uint8x16_t hit = vorrq_u8(vceqq_u8(v, vk[0]), vceqq_u8(v, vk[1]));
            if (vminvq_u8(hit) == 0u) {
                uint32_t stops = sf_neon_movemask(hit) ^ 0xffffu;
                return i + (size_t)__builtin_ctz(stops);
            }
            i += 16;
        }
    } else if (k <= 4) {
        while (i + 16 <= n) {
            uint8x16_t v = vld1q_u8(p + i);
            uint8x16_t h01 = vorrq_u8(vceqq_u8(v, vk[0]), vceqq_u8(v, vk[1]));
            uint8x16_t h23 = vorrq_u8(vceqq_u8(v, vk[2]), vceqq_u8(v, vk[3]));
            uint8x16_t hit = vorrq_u8(h01, h23);
            if (vminvq_u8(hit) == 0u) {
                uint32_t stops = sf_neon_movemask(hit) ^ 0xffffu;
                return i + (size_t)__builtin_ctz(stops);
            }
            i += 16;
        }
    } else {
        while (i + 16 <= n) {
            uint8x16_t v = vld1q_u8(p + i);
            uint8x16_t h01 = vorrq_u8(vceqq_u8(v, vk[0]), vceqq_u8(v, vk[1]));
            uint8x16_t h23 = vorrq_u8(vceqq_u8(v, vk[2]), vceqq_u8(v, vk[3]));
            uint8x16_t h45 = vorrq_u8(vceqq_u8(v, vk[4]), vceqq_u8(v, vk[5]));
            uint8x16_t h67 = vorrq_u8(vceqq_u8(v, vk[6]), vceqq_u8(v, vk[7]));
            uint8x16_t hit = vorrq_u8(vorrq_u8(h01, h23), vorrq_u8(h45, h67));
            if (vminvq_u8(hit) == 0u) {
                uint32_t stops = sf_neon_movemask(hit) ^ 0xffffu;
                return i + (size_t)__builtin_ctz(stops);
            }
            i += 16;
        }
    }
    for (; i < n; ++i) {
        uint8_t u = p[i];
        int found = 0;
        for (size_t m = 0; m < k; ++m) {
            if (u == keys[m]) { found = 1; break; }
        }
        if (!found) return i;
    }
    return n;
}

static inline size_t sf_skip_range_neon(
        const uint8_t *p, size_t n, uint8_t lo, uint8_t hi) {
    size_t i = 0;
    uint8x16_t vlo = vdupq_n_u8(lo);
    uint8x16_t vspan = vdupq_n_u8((uint8_t)(hi - lo));
    while (i + 16 <= n) {
        uint8x16_t v = vld1q_u8(p + i);
        uint8x16_t out = vcgtq_u8(vsubq_u8(v, vlo), vspan);
        if (vmaxvq_u8(out) != 0u) {
            return i + (size_t)__builtin_ctz(sf_neon_movemask(out));
        }
        i += 16;
    }
    for (; i < n; ++i) {
        if (p[i] < lo || p[i] > hi) return i;
    }
    return n;
}

static inline ptrdiff_t sf_find_byte_neon(const uint8_t *p, size_t n, uint8_t k) {
    size_t i = 0;
    uint8x16_t vk = vdupq_n_u8(k);
    while (i + 16 <= n) {
        uint8x16_t v = vld1q_u8(p + i);
        uint8x16_t hit = vceqq_u8(v, vk);
        if (vmaxvq_u8(hit) != 0u) {
            return (ptrdiff_t)(i + (size_t)__builtin_ctz(sf_neon_movemask(hit)));
        }
        i += 16;
    }
    for (; i < n; ++i) {
        if (p[i] == k) return (ptrdiff_t)i;
    }
    return -1;
}

static inline size_t sf_count_byte_neon(const uint8_t *p, size_t n, uint8_t k) {
    size_t i = 0;
    size_t total = 0;
    uint8x16_t vk = vdupq_n_u8(k);
    while (i + 16 <= n) {
        size_t blocks = (n - i) / 16;
        if (blocks > 255) blocks = 255;
        uint8x16_t acc = vdupq_n_u8(0u);
        for (size_t b = 0; b < blocks; ++b) {
            uint8x16_t v = vld1q_u8(p + i);
            acc = vsubq_u8(acc, vceqq_u8(v, vk));
            i += 16;
        }
        total += (size_t)vaddlvq_u8(acc);
    }
    for (; i < n; ++i) {
        if (p[i] == k) ++total;
    }
    return total;
}

static inline int sf_is_ascii_neon(const uint8_t *p, size_t n) {
    size_t i = 0;
    while (i + 16 <= n) {
        uint8x16_t v = vld1q_u8(p + i);
        if (vmaxvq_u8(v) >= 128u) return 0;
        i += 16;
    }
    for (; i < n; ++i) {
        if (p[i] >= 128u) return 0;
    }
    return 1;
}
#else
static inline size_t sf_scan_until_neon(
        const uint8_t *p, size_t n, uint8_t a, uint8_t b, uint8_t below,
        int *out_non_ascii) {
    int seen = 0;
    for (size_t i = 0; i < n; ++i) {
        uint8_t u = p[i];
        if (u == a || u == b || u < below) {
            *out_non_ascii = seen;
            return i;
        }
        if (u >= 128u) seen = 1;
    }
    *out_non_ascii = seen;
    return n;
}

static inline ptrdiff_t sf_find_any_neon(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    for (size_t i = 0; i < n; ++i) {
        uint8_t u = p[i];
        for (size_t m = 0; m < k; ++m) {
            if (u == keys[m]) return (ptrdiff_t)i;
        }
    }
    return -1;
}

static inline size_t sf_skip_in_neon(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    for (size_t i = 0; i < n; ++i) {
        uint8_t u = p[i];
        int found = 0;
        for (size_t m = 0; m < k; ++m) {
            if (u == keys[m]) { found = 1; break; }
        }
        if (!found) return i;
    }
    return n;
}

static inline size_t sf_skip_range_neon(
        const uint8_t *p, size_t n, uint8_t lo, uint8_t hi) {
    for (size_t i = 0; i < n; ++i) {
        if (p[i] < lo || p[i] > hi) return i;
    }
    return n;
}

static inline ptrdiff_t sf_find_byte_neon(const uint8_t *p, size_t n, uint8_t k) {
    for (size_t i = 0; i < n; ++i) {
        if (p[i] == k) return (ptrdiff_t)i;
    }
    return -1;
}

static inline size_t sf_count_byte_neon(const uint8_t *p, size_t n, uint8_t k) {
    size_t total = 0;
    for (size_t i = 0; i < n; ++i) {
        if (p[i] == k) ++total;
    }
    return total;
}

static inline int sf_is_ascii_neon(const uint8_t *p, size_t n) {
    for (size_t i = 0; i < n; ++i) {
        if (p[i] >= 128u) return 0;
    }
    return 1;
}
#endif /* __ARM_NEON */

#if defined(__linux__) && defined(SF_ENABLE_SVE)
#ifndef SF_SVE_WIDTH_CHECKED
#define SF_SVE_WIDTH_CHECKED 1
/* Reject fixed -msve-vector-bits=N builds; SVE must stay scalable.
   Run once per TU after flushing any lazy target state left in GCC's
   global_options by an earlier __attribute__((target(...))) function. */
#if defined(__GNUC__) && !defined(__clang__)
static inline void sf_sve_flush_target_(void) {}
#pragma GCC push_options
#pragma GCC target("+sve")
#ifndef __ARM_FEATURE_SVE_BITS
#error "simdfonyScalable needs integrated GCC preprocessing to check -msve-vector-bits=scalable"
#endif
#endif
#if defined(__ARM_FEATURE_SVE_BITS) && __ARM_FEATURE_SVE_BITS > 0
#error "simdfonyScalable requires -msve-vector-bits=scalable"
#endif
#if defined(__GNUC__) && !defined(__clang__)
#pragma GCC pop_options
#endif
#endif /* SF_SVE_WIDTH_CHECKED */

#if defined(__clang__)
#define SF_SVE_ATTR __attribute__((target("sve"), noinline, unused))
#else
#define SF_SVE_ATTR __attribute__((target("+sve"), noinline, unused))
#endif
#include <arm_sve.h>

static SF_SVE_ATTR size_t sf_scan_until_sve(
        const uint8_t *p, size_t n, uint8_t a, uint8_t b, uint8_t below,
        int *out_non_ascii) {
    size_t i = 0;
    int seen = 0;
    svuint8_t va = svdup_n_u8(a);
    svuint8_t vb = svdup_n_u8(b);
    svuint8_t vbelow = svdup_n_u8(below);
    while (i < n) {
        svbool_t active = svwhilelt_b8_u64(i, n);
        svuint8_t v = svld1_u8(active, p + i);
        svbool_t stops = svorr_b_z(active,
            svorr_b_z(active, svcmpeq_u8(active, v, va), svcmpeq_u8(active, v, vb)),
            svcmplt_u8(active, v, vbelow));
        if (svptest_any(active, stops)) {
            svbool_t before = svbrkb_b_z(active, stops);
            if (!seen && svptest_any(before, svcmpge_n_u8(before, v, 128u))) {
                seen = 1;
            }
            *out_non_ascii = seen;
            return i + svcntp_b8(active, before);
        }
        if (!seen && svptest_any(active, svcmpge_n_u8(active, v, 128u))) {
            seen = 1;
        }
        i += svcntb();
    }
    *out_non_ascii = seen;
    return n;
}

static SF_SVE_ATTR ptrdiff_t sf_find_any_sve(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    size_t i = 0;
    while (i < n) {
        svbool_t active = svwhilelt_b8_u64(i, n);
        svuint8_t v = svld1_u8(active, p + i);
        svbool_t match = svcmpeq_n_u8(active, v, keys[0]);
        for (size_t m = 1; m < k; ++m) {
            match = svorr_b_z(active, match, svcmpeq_n_u8(active, v, keys[m]));
        }
        if (svptest_any(active, match)) {
            return (ptrdiff_t)(i + svcntp_b8(active, svbrkb_b_z(active, match)));
        }
        i += svcntb();
    }
    return -1;
}

static SF_SVE_ATTR size_t sf_skip_in_sve(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    size_t i = 0;
    while (i < n) {
        svbool_t active = svwhilelt_b8_u64(i, n);
        svuint8_t v = svld1_u8(active, p + i);
        svbool_t match = svcmpeq_n_u8(active, v, keys[0]);
        for (size_t m = 1; m < k; ++m) {
            match = svorr_b_z(active, match, svcmpeq_n_u8(active, v, keys[m]));
        }
        svbool_t stops = svbic_b_z(active, active, match);
        if (svptest_any(active, stops)) {
            return i + svcntp_b8(active, svbrkb_b_z(active, stops));
        }
        i += svcntb();
    }
    return n;
}

static SF_SVE_ATTR size_t sf_skip_range_sve(
        const uint8_t *p, size_t n, uint8_t lo, uint8_t hi) {
    size_t i = 0;
    uint8_t span = (uint8_t)(hi - lo);
    while (i < n) {
        svbool_t active = svwhilelt_b8_u64(i, n);
        svuint8_t v = svld1_u8(active, p + i);
        svbool_t stops = svcmpgt_n_u8(active, svsub_n_u8_x(active, v, lo), span);
        if (svptest_any(active, stops)) {
            return i + svcntp_b8(active, svbrkb_b_z(active, stops));
        }
        i += svcntb();
    }
    return n;
}

static SF_SVE_ATTR ptrdiff_t sf_find_byte_sve(const uint8_t *p, size_t n, uint8_t k) {
    size_t i = 0;
    while (i < n) {
        svbool_t active = svwhilelt_b8_u64(i, n);
        svuint8_t v = svld1_u8(active, p + i);
        svbool_t match = svcmpeq_n_u8(active, v, k);
        if (svptest_any(active, match)) {
            return (ptrdiff_t)(i + svcntp_b8(active, svbrkb_b_z(active, match)));
        }
        i += svcntb();
    }
    return -1;
}

static SF_SVE_ATTR size_t sf_count_byte_sve(const uint8_t *p, size_t n, uint8_t k) {
    size_t i = 0;
    size_t total = 0;
    while (i < n) {
        svbool_t active = svwhilelt_b8_u64(i, n);
        svuint8_t v = svld1_u8(active, p + i);
        total += svcntp_b8(active, svcmpeq_n_u8(active, v, k));
        i += svcntb();
    }
    return total;
}

static SF_SVE_ATTR int sf_is_ascii_sve(const uint8_t *p, size_t n) {
    size_t i = 0;
    while (i < n) {
        svbool_t active = svwhilelt_b8_u64(i, n);
        svuint8_t v = svld1_u8(active, p + i);
        if (svptest_any(active, svcmpge_n_u8(active, v, 128u))) return 0;
        i += svcntb();
    }
    return 1;
}

#undef SF_SVE_ATTR
#endif /* __linux__ && SF_ENABLE_SVE */

/* =========================================================================
   RISC-V 64: static RVV (using returned vl, never VLMAX)
   ========================================================================= */
#elif defined(__riscv_vector) && __riscv_v_elen_fp >= 32
#include <riscv_vector.h>

static inline size_t sf_scan_until_rvv(
        const uint8_t *p, size_t n, uint8_t a, uint8_t b, uint8_t below,
        int *out_non_ascii) {
    size_t i = 0;
    int seen = 0;
    while (i < n) {
        size_t vl = __riscv_vsetvl_e8m1(n - i);
        vuint8m1_t v = __riscv_vle8_v_u8m1(p + i, vl);
        vbool8_t stops = __riscv_vmor_mm_b8(
            __riscv_vmor_mm_b8(__riscv_vmseq_vx_u8m1_b8(v, a, vl),
                               __riscv_vmseq_vx_u8m1_b8(v, b, vl), vl),
            __riscv_vmsltu_vx_u8m1_b8(v, below, vl), vl);
        long first = __riscv_vfirst_m_b8(stops, vl);
        if (first >= 0) {
            if (!seen && first > 0) {
                vbool8_t hi = __riscv_vmsgeu_vx_u8m1_b8(v, 128u, (size_t)first);
                if (__riscv_vfirst_m_b8(hi, (size_t)first) >= 0) seen = 1;
            }
            *out_non_ascii = seen;
            return i + (size_t)first;
        }
        if (!seen) {
            vbool8_t hi = __riscv_vmsgeu_vx_u8m1_b8(v, 128u, vl);
            if (__riscv_vfirst_m_b8(hi, vl) >= 0) seen = 1;
        }
        i += vl;
    }
    *out_non_ascii = seen;
    return n;
}

static inline ptrdiff_t sf_find_any_rvv(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    size_t i = 0;
    while (i < n) {
        size_t vl = __riscv_vsetvl_e8m1(n - i);
        vuint8m1_t v = __riscv_vle8_v_u8m1(p + i, vl);
        vbool8_t match = __riscv_vmseq_vx_u8m1_b8(v, keys[0], vl);
        for (size_t m = 1; m < k; ++m) {
            match = __riscv_vmor_mm_b8(match, __riscv_vmseq_vx_u8m1_b8(v, keys[m], vl), vl);
        }
        long first = __riscv_vfirst_m_b8(match, vl);
        if (first >= 0) return (ptrdiff_t)(i + (size_t)first);
        i += vl;
    }
    return -1;
}

static inline size_t sf_skip_in_rvv(
        const uint8_t *p, size_t n, const uint8_t *keys, size_t k) {
    size_t i = 0;
    while (i < n) {
        size_t vl = __riscv_vsetvl_e8m1(n - i);
        vuint8m1_t v = __riscv_vle8_v_u8m1(p + i, vl);
        vbool8_t match = __riscv_vmseq_vx_u8m1_b8(v, keys[0], vl);
        for (size_t m = 1; m < k; ++m) {
            match = __riscv_vmor_mm_b8(match, __riscv_vmseq_vx_u8m1_b8(v, keys[m], vl), vl);
        }
        long first = __riscv_vfirst_m_b8(__riscv_vmnot_m_b8(match, vl), vl);
        if (first >= 0) return i + (size_t)first;
        i += vl;
    }
    return n;
}

static inline size_t sf_skip_range_rvv(
        const uint8_t *p, size_t n, uint8_t lo, uint8_t hi) {
    size_t i = 0;
    uint8_t span = (uint8_t)(hi - lo);
    while (i < n) {
        size_t vl = __riscv_vsetvl_e8m1(n - i);
        vuint8m1_t v = __riscv_vle8_v_u8m1(p + i, vl);
        vbool8_t stops = __riscv_vmsgtu_vx_u8m1_b8(__riscv_vsub_vx_u8m1(v, lo, vl), span, vl);
        long first = __riscv_vfirst_m_b8(stops, vl);
        if (first >= 0) return i + (size_t)first;
        i += vl;
    }
    return n;
}

static inline ptrdiff_t sf_find_byte_rvv(const uint8_t *p, size_t n, uint8_t k) {
    size_t i = 0;
    while (i < n) {
        size_t vl = __riscv_vsetvl_e8m1(n - i);
        vuint8m1_t v = __riscv_vle8_v_u8m1(p + i, vl);
        long first = __riscv_vfirst_m_b8(__riscv_vmseq_vx_u8m1_b8(v, k, vl), vl);
        if (first >= 0) return (ptrdiff_t)(i + (size_t)first);
        i += vl;
    }
    return -1;
}

static inline size_t sf_count_byte_rvv(const uint8_t *p, size_t n, uint8_t k) {
    size_t i = 0;
    size_t total = 0;
    while (i < n) {
        size_t vl = __riscv_vsetvl_e8m1(n - i);
        vuint8m1_t v = __riscv_vle8_v_u8m1(p + i, vl);
        total += (size_t)__riscv_vcpop_m_b8(__riscv_vmseq_vx_u8m1_b8(v, k, vl), vl);
        i += vl;
    }
    return total;
}

static inline int sf_is_ascii_rvv(const uint8_t *p, size_t n) {
    size_t i = 0;
    while (i < n) {
        size_t vl = __riscv_vsetvl_e8m1(n - i);
        vuint8m1_t v = __riscv_vle8_v_u8m1(p + i, vl);
        if (__riscv_vfirst_m_b8(__riscv_vmsgeu_vx_u8m1_b8(v, 128u, vl), vl) >= 0) return 0;
        i += vl;
    }
    return 1;
}
#endif

#endif /* SIMDFONY_V2_BYTESCAN_H */
