#ifndef SIMDFONY_BYTES_H
#define SIMDFONY_BYTES_H

/* The only bit extraction boundary: bit i corresponds to address i on every
   architecture. No casts of Nimony array types to aligned vector pointers. */
#include <stdint.h>
#include <stddef.h>

#if defined(__SSE2__)
#include <immintrin.h>
#elif defined(__aarch64__) && defined(__ARM_NEON)
#include <arm_neon.h>
#elif defined(__wasm_simd128__)
#include <wasm_simd128.h>
#endif

/* ge is a compile-time constant (0 for equality, 1 for unsigned >=).
   This header is shared with the independently targeted kernel units. */
static inline uint64_t sf_compare(const uint8_t *a, const uint8_t *b, size_t n, int ge) {
    uint64_t bits = 0;
    size_t i = 0;
#if defined(__AVX512BW__)
    if (n == 64) {
        __m512i x = _mm512_loadu_si512(a), y = _mm512_loadu_si512(b);
        return ge ? _mm512_cmpge_epu8_mask(x, y) : _mm512_cmpeq_epi8_mask(x, y);
    }
#endif
#if defined(__AVX2__)
    for (; i + 32 <= n; i += 32) {
        __m256i x = _mm256_loadu_si256((const __m256i_u *)(a+i));
        __m256i y = _mm256_loadu_si256((const __m256i_u *)(b+i));
        __m256i m = _mm256_cmpeq_epi8(x, ge ? _mm256_max_epu8(x, y) : y);
        bits |= (uint64_t)(uint32_t)_mm256_movemask_epi8(m) << i;
    }
#endif
    for (; i + 16 <= n; i += 16) {
#if defined(__SSE2__)
        __m128i x = _mm_loadu_si128((const __m128i_u *)(a+i));
        __m128i y = _mm_loadu_si128((const __m128i_u *)(b+i));
        __m128i m = _mm_cmpeq_epi8(x, ge ? _mm_max_epu8(x, y) : y);
        bits |= (uint64_t)_mm_movemask_epi8(m) << i;
#elif defined(__aarch64__) && defined(__ARM_NEON)
        uint8x16_t x = vld1q_u8(a+i), y = vld1q_u8(b+i);
        uint8x16_t m = ge ? vcgeq_u8(x, y) : vceqq_u8(x, y);
        /* Load in address order on little- and big-endian AArch64. */
        static const uint8_t weights[16] = {1,2,4,8,16,32,64,128,1,2,4,8,16,32,64,128};
        m = vandq_u8(m, vld1q_u8(weights));
        bits |= (uint64_t)vaddv_u8(vget_low_u8(m)) << i;
        bits |= (uint64_t)vaddv_u8(vget_high_u8(m)) << (i+8);
#elif defined(__wasm_simd128__)
        v128_t x = wasm_v128_load(a+i), y = wasm_v128_load(b+i);
        bits |= (uint64_t)wasm_i8x16_bitmask(ge ? wasm_u8x16_ge(x,y) : wasm_i8x16_eq(x,y)) << i;
#else
        break;
#endif
    }
    for (; i < n; ++i) bits |= (uint64_t)(ge ? a[i] >= b[i] : a[i] == b[i]) << i;
    return bits;
}
#endif
