#ifndef SIMDFONY_V2_FILTER_H
#define SIMDFONY_V2_FILTER_H

#include "probe.h"

#if defined(__x86_64__)
#include <immintrin.h>

/* Single body template for all six unsigned byte comparisons (§7.6–7.7).
   Exact Intel _mm512_cmp_epu8_mask immediates:
     == -> 0, < -> 1, <= -> 2, != -> 4, >= -> 5, > -> 6.
   Invariant: 0 <= w <= r <= n. For each full block n - r >= 64:
   load all 64 bytes before any store; w + 64 <= r + 64 <= n guarantees
   no write ever reaches unread input or passes n.
   Static + noinline + unused keeps unreferenced ops out of release ELFs
   without special linker flags when called through the single non-generic
   owner in trusted/filter.nim. */
#define SF_DEFINE_KEEP(name, cmp_imm, tail_op)                                \
static __attribute__((target(SF_TARGET_VBMI2), noinline, unused))             \
size_t name(uint8_t *p, size_t n, uint8_t key) {                              \
    const __m512i needle = _mm512_set1_epi8((char)key);                       \
    size_t r = 0, w = 0;                                                      \
    for (; n - r >= 64; r += 64) {                                            \
        __m512i v = _mm512_loadu_si512(p + r);                                \
        __mmask64 m = _mm512_cmp_epu8_mask(v, needle, (cmp_imm));             \
        if (m == 0) continue;                                                 \
        if (m == UINT64_MAX) {                                                \
            if (w != r) _mm512_storeu_si512(p + w, v);                        \
        } else {                                                              \
            _mm512_storeu_si512(p + w, _mm512_maskz_compress_epi8(m, v));     \
        }                                                                     \
        w += (size_t)__builtin_popcountll(m);                                 \
    }                                                                         \
    for (; r < n; ++r) {                                                      \
        uint8_t v = p[r];                                                     \
        if (v tail_op key) {                                                  \
            p[w] = v;                                                         \
            ++w;                                                              \
        }                                                                     \
    }                                                                         \
    return w;                                                                 \
}

SF_DEFINE_KEEP(sf_keep_eq, 0, ==)
SF_DEFINE_KEEP(sf_keep_ne, 4, !=)
SF_DEFINE_KEEP(sf_keep_lt, 1, <)
SF_DEFINE_KEEP(sf_keep_le, 2, <=)
SF_DEFINE_KEEP(sf_keep_gt, 6, >)
SF_DEFINE_KEEP(sf_keep_ge, 5, >=)

#undef SF_DEFINE_KEEP
#endif

#endif
