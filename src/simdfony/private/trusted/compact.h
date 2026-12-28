#ifndef SIMDFONY_V2_COMPACT_H
#define SIMDFONY_V2_COMPACT_H

/* Static-only value compaction. Uses compiler-defined target macros only —
   ZERO runtime CPU probing inside ordinary Pack value operations (§4.2). */
#include <stdint.h>
#include <stddef.h>

#if defined(__aarch64__) && (defined(__ARM_NEON) || defined(__ARM_NEON__)) && defined(__AARCH64EL__)
#define SF_COMPACT_NEON 1
#else
#define SF_COMPACT_NEON 0
#endif

#if (defined(__x86_64__) && (defined(__SSSE3__) || defined(__AVX2__))) || SF_COMPACT_NEON
static inline unsigned sf_count8(unsigned m) {
    return (unsigned)__builtin_popcount(m & 255u);
}
static inline uint64_t sf_indices8(unsigned m) {
    static const uint32_t table[16] = {
        0x80808080u, 0x80808000u, 0x80808001u, 0x80800100u,
        0x80808002u, 0x80800200u, 0x80800201u, 0x80020100u,
        0x80808003u, 0x80800300u, 0x80800301u, 0x80030100u,
        0x80800302u, 0x80030200u, 0x80030201u, 0x03020100u
    };
    unsigned shift = 8u * sf_count8(m & 15u);
    uint64_t lo = table[m & 15u];
    uint64_t hi = table[(m >> 4) & 15u] + 0x04040404u;
    return (lo & ((UINT64_C(1) << shift) - 1u)) |
           ((hi | UINT64_C(0x8080808000000000)) << shift);
}
#define SF_HI8 UINT64_C(0x0808080808080808)
#endif

#if defined(__x86_64__) && (defined(__SSSE3__) || defined(__AVX2__) || defined(__AVX512BW__) || defined(__AVX512VBMI2__))
#include <immintrin.h>
#endif

#if SF_COMPACT_NEON
#include <arm_neon.h>
#endif

/* vlm reads the lowest-numbered lanes from the first byte of the mask. */
#if defined(__riscv_vector) && defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__
#define SF_COMPACT_RVV 1
#include <riscv_vector.h>
#else
#define SF_COMPACT_RVV 0
#endif

static inline int sf_compact_static(
        uint8_t *out, const uint8_t *in, size_t count, size_t elem_size, uint64_t bits) {
#if defined(__x86_64__)
#if defined(__AVX512BW__)
    if (count * elem_size == 64 && elem_size == 4) {
        __m512i v = _mm512_loadu_si512(in);
        _mm512_storeu_si512(out, _mm512_maskz_compress_epi32((__mmask16)bits, v));
        return 1;
    }
    if (count * elem_size == 64 && elem_size == 8) {
        __m512i v = _mm512_loadu_si512(in);
        _mm512_storeu_si512(out, _mm512_maskz_compress_epi64((__mmask8)bits, v));
        return 1;
    }
#endif
#if defined(__AVX512VBMI2__)
    if (count * elem_size == 64 && elem_size == 1) {
        __m512i v = _mm512_loadu_si512(in);
        _mm512_storeu_si512(out, _mm512_maskz_compress_epi8((__mmask64)bits, v));
        return 1;
    }
    if (count * elem_size == 64 && elem_size == 2) {
        __m512i v = _mm512_loadu_si512(in);
        _mm512_storeu_si512(out, _mm512_maskz_compress_epi16((__mmask32)bits, v));
        return 1;
    }
#endif
#if defined(__AVX2__)
    if (elem_size == 1 && count >= 32 && (count % 32) == 0) {
        for (size_t i = 0; i < count; i += 32, bits >>= 32) {
            __m256i ctl = _mm256_set_epi64x(
                (long long)(sf_indices8((unsigned)(bits >> 24)) + SF_HI8),
                (long long)sf_indices8((unsigned)(bits >> 16)),
                (long long)(sf_indices8((unsigned)(bits >> 8)) + SF_HI8),
                (long long)sf_indices8((unsigned)bits));
            __m256i x = _mm256_shuffle_epi8(_mm256_loadu_si256((const __m256i_u *)(in + i)), ctl);
            __m128i lo = _mm256_castsi256_si128(x), hi = _mm256_extracti128_si256(x, 1);
            _mm_storel_epi64((__m128i_u *)out, lo);
            out += sf_count8((unsigned)bits);
            _mm_storel_epi64((__m128i_u *)out, _mm_srli_si128(lo, 8));
            out += sf_count8((unsigned)(bits >> 8));
            _mm_storel_epi64((__m128i_u *)out, hi);
            out += sf_count8((unsigned)(bits >> 16));
            _mm_storel_epi64((__m128i_u *)out, _mm_srli_si128(hi, 8));
            out += sf_count8((unsigned)(bits >> 24));
        }
        return 1;
    }
#endif
#if defined(__SSSE3__)
    if (elem_size == 1 && count >= 32 && (count % 16) == 0) {
        for (size_t i = 0; i < count; i += 16, bits >>= 16) {
            __m128i ctl = _mm_set_epi64x(
                (long long)(sf_indices8((unsigned)(bits >> 8)) + SF_HI8),
                (long long)sf_indices8((unsigned)bits));
            __m128i x = _mm_shuffle_epi8(_mm_loadu_si128((const __m128i_u *)(in + i)), ctl);
            _mm_storel_epi64((__m128i_u *)out, x);
            out += sf_count8((unsigned)bits);
            _mm_storel_epi64((__m128i_u *)out, _mm_srli_si128(x, 8));
            out += sf_count8((unsigned)(bits >> 8));
        }
        return 1;
    }
#endif
    (void)out; (void)in; (void)count; (void)elem_size; (void)bits;
    return 0;
#elif SF_COMPACT_NEON
    if (elem_size == 1 && count >= 16 && (count % 16) == 0) {
        for (size_t i = 0; i < count; i += 16, bits >>= 16) {
            uint64x2_t idx = {sf_indices8((unsigned)bits),
                              sf_indices8((unsigned)(bits >> 8)) + SF_HI8};
            uint8x16_t x = vqtbl1q_u8(vld1q_u8(in + i), vreinterpretq_u8_u64(idx));
            vst1_u8(out, vget_low_u8(x));
            out += sf_count8((unsigned)bits);
            vst1_u8(out, vget_high_u8(x));
            out += sf_count8((unsigned)(bits >> 8));
        }
        return 1;
    }
    return 0;
#elif SF_COMPACT_RVV
    if (elem_size == 1 && count >= 16 && (count % 16) == 0) {
        for (size_t i = 0; i < count;) {
            size_t vl = __riscv_vsetvl_e8m1(count - i);
            uint64_t tail = bits >> i;
            vbool8_t keep = __riscv_vlm_v_b8((const uint8_t *)&tail, vl);
            vuint8m1_t v = __riscv_vle8_v_u8m1(in + i, vl);
            vuint8m1_t packed = __riscv_vcompress_vm_u8m1(v, keep, vl);
            size_t used = __riscv_vcpop_m_b8(keep, vl);
            __riscv_vse8_v_u8m1(out, packed, used);
            out += used;
            i += vl;
        }
        return 1;
    }
    return 0;
#else
    (void)out; (void)in; (void)count; (void)elem_size; (void)bits;
    return 0;
#endif
}
#endif
