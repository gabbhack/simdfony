#ifndef SIMDFONY_UTF8_H
#define SIMDFONY_UTF8_H

#include <emmintrin.h>
#include <stdint.h>
#include <string.h>

/* Signed comparisons preserve byte order within the non-ASCII half. */
static inline unsigned sf_utf8_gt(__m128i x, int b) {
    return (unsigned)_mm_movemask_epi8(_mm_cmpgt_epi8(x, _mm_set1_epi8((char)b)));
}

static inline unsigned sf_utf8_eq(__m128i x, int b) {
    return (unsigned)_mm_movemask_epi8(_mm_cmpeq_epi8(x, _mm_set1_epi8((char)b)));
}

static inline int sf_utf8_valid(const uint8_t *p, size_t n) {
    __m128i prev = _mm_setzero_si128();
    unsigned carry = 0;
    while (n > 0) {
        __m128i x;
        if (n >= 16) {
            x = _mm_loadu_si128((const __m128i_u *)p);
            p += 16;
            n -= 16;
        } else {
            /* ASCII padding cannot complete a truncated sequence. */
            uint8_t tail[16] = {0};
            memcpy(tail, p, n);
            x = _mm_loadu_si128((const __m128i_u *)tail);
            n = 0;
        }
        unsigned hi = (unsigned)_mm_movemask_epi8(x);
        if (!hi) {
            if (carry) return 0;
            prev = x;
            continue;
        }

        /* Each lead requires one to three continuations, possibly in the next block. */
        unsigned lead = hi & sf_utf8_gt(x, 0xbf);
        unsigned three = hi & sf_utf8_gt(x, 0xdf);
        unsigned four = hi & sf_utf8_gt(x, 0xef);
        unsigned needed = carry | (lead << 1) | (three << 2) | (four << 3);
        if ((needed & 0xffffu) != (hi ^ lead)) return 0;
        if ((lead & ~sf_utf8_gt(x, 0xc1)) | (hi & sf_utf8_gt(x, 0xf4))) return 0;

        /* Restrict the second byte to exclude overlongs, surrogates and > U+10FFFF. */
        __m128i before = _mm_or_si128(_mm_slli_si128(x, 1), _mm_srli_si128(prev, 15));
        unsigned ge_a0 = sf_utf8_gt(x, 0x9f);
        unsigned ge_90 = sf_utf8_gt(x, 0x8f);
        if ((sf_utf8_eq(before, 0xe0) & ~ge_a0) | (sf_utf8_eq(before, 0xed) & ge_a0) |
            (sf_utf8_eq(before, 0xf0) & ~ge_90) | (sf_utf8_eq(before, 0xf4) & ge_90))
            return 0;
        prev = x;
        carry = needed >> 16;
    }
    return carry == 0;
}

#endif
