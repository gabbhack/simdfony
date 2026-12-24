#ifndef SIMDFONY_COMPACT_H
#define SIMDFONY_COMPACT_H
#include <stdint.h>
#include <stddef.h>

/* The packed control words below are in little-endian address order. */
#if defined(__aarch64__) && defined(__ARM_NEON) && defined(__AARCH64EL__)
#define SF_COMPACT_NEON 1
#else
#define SF_COMPACT_NEON 0
#endif

/* Pack the selected byte indices of two nibbles into eight control bytes.
   0x80 and above zero the output in both PSHUFB and TBL. All targets of
   this adapter are little-endian. No data-dependent table generation. */
#if defined(__x86_64__) || SF_COMPACT_NEON
static inline unsigned sf_count8(unsigned m) {
    return __builtin_popcount(m & 255u);
}
static inline uint64_t sf_indices8(unsigned m) {
    static const uint32_t table[16] = {
        0x80808080, 0x80808000, 0x80808001, 0x80800100,
        0x80808002, 0x80800200, 0x80800201, 0x80020100,
        0x80808003, 0x80800300, 0x80800301, 0x80030100,
        0x80800302, 0x80030200, 0x80030201, 0x03020100
    };
    unsigned shift = 8 * sf_count8(m & 15);
    uint64_t lo = table[m & 15];
    uint64_t hi = table[(m >> 4) & 15] + 0x04040404u;
    return (lo & ((UINT64_C(1) << shift) - 1)) |
           ((hi | UINT64_C(0x8080808000000000)) << shift);
}
#define SF_HI8 UINT64_C(0x0808080808080808)
#endif

#if defined(__x86_64__)
#include "targets.h"
/* Each store covers 8 bytes. Its starting offset is at most the number
   consumed BEFORE the corresponding group, so even all-true fits. Padding
   is zeroed, and the next store overwrites the preceding zero suffix. */
static __attribute__((target("ssse3"),unused)) void sf_compact16(
        uint8_t *out, const uint8_t *in, size_t n, uint64_t bits) {
    for (size_t i = 0; i < n; i += 16, bits >>= 16) {
        __m128i ctl = _mm_set_epi64x(sf_indices8(bits >> 8) + SF_HI8, sf_indices8(bits));
        __m128i x = _mm_shuffle_epi8(_mm_loadu_si128((const __m128i_u *)(in + i)), ctl);
        _mm_storel_epi64((__m128i_u *)out, x);
        out += sf_count8(bits);
        _mm_storel_epi64((__m128i_u *)out, _mm_srli_si128(x, 8));
        out += sf_count8(bits >> 8);
    }
}
static __attribute__((target(SF_MID),unused)) void sf_compact32(
        uint8_t *out, const uint8_t *in, size_t n, uint64_t bits) {
    for (size_t i = 0; i < n; i += 32, bits >>= 32) {
        __m256i ctl = _mm256_set_epi64x(sf_indices8(bits >> 24) + SF_HI8, sf_indices8(bits >> 16),
                                        sf_indices8(bits >> 8) + SF_HI8, sf_indices8(bits));
        __m256i x = _mm256_shuffle_epi8(_mm256_loadu_si256((const __m256i_u *)(in+i)), ctl);
        __m128i lo = _mm256_castsi256_si128(x), hi = _mm256_extracti128_si256(x, 1);
        _mm_storel_epi64((__m128i_u *)out, lo);
        out += sf_count8(bits);
        _mm_storel_epi64((__m128i_u *)out, _mm_srli_si128(lo, 8));
        out += sf_count8(bits >> 8);
        _mm_storel_epi64((__m128i_u *)out, hi);
        out += sf_count8(bits >> 16);
        _mm_storel_epi64((__m128i_u *)out, _mm_srli_si128(hi, 8));
        out += sf_count8(bits >> 24);
    }
}
static __attribute__((target(SF_WIDE ",avx512vbmi2"),unused)) void sf_compact_bw(
        uint8_t *out, const uint8_t *in, size_t size, uint64_t bits) {
    __m512i v = _mm512_loadu_si512(in);
    _mm512_storeu_si512(out, size == 1 ? _mm512_maskz_compress_epi8(bits, v)
                                       : _mm512_maskz_compress_epi16(bits, v));
}
static __attribute__((target(SF_WIDE),unused)) void sf_compact_dq(
        uint8_t *out, const uint8_t *in, size_t size, uint64_t bits) {
    __m512i v = _mm512_loadu_si512(in);
    _mm512_storeu_si512(out, size == 4 ? _mm512_maskz_compress_epi32(bits, v)
                                       : _mm512_maskz_compress_epi64(bits, v));
}
#elif defined(__aarch64__)
static inline int sf_compact_neon(void) { return SF_COMPACT_NEON; }
#if SF_COMPACT_NEON
#include <arm_neon.h>
static inline void sf_compact16(uint8_t *out, const uint8_t *in, size_t n, uint64_t bits) {
    for (size_t i = 0; i < n; i += 16, bits >>= 16) {
        uint64x2_t idx = {sf_indices8(bits), sf_indices8(bits >> 8) + SF_HI8};
        uint8x16_t x = vqtbl1q_u8(vld1q_u8(in+i), vreinterpretq_u8_u64(idx));
        vst1_u8(out, vget_low_u8(x));
        out += sf_count8(bits);
        vst1_u8(out, vget_high_u8(x));
        out += sf_count8(bits >> 8);
    }
}
#else
/* Non-NEON and big-endian AArch64: retain the zero suffix supplied by the
   caller, exactly as with the shuffle and scalable implementations. */
static inline void sf_compact16(uint8_t *out, const uint8_t *in, size_t n, uint64_t bits) {
    for (size_t i = 0; i < n; ++i, bits >>= 1)
        if (bits & 1) *out++ = in[i];
}
#endif
#elif defined(__riscv_vector)
#include <riscv_vector.h>
static inline void sf_compact_rvv(uint8_t *out, const uint8_t *in, size_t n, uint64_t bits) {
    for (size_t i = 0; i < n;) {
        size_t vl = __riscv_vsetvl_e8m1(n-i);
        uint64_t tail = bits >> i;
        vbool8_t keep = __riscv_vlm_v_b8((const uint8_t *)&tail, vl);
        vuint8m1_t v = __riscv_vle8_v_u8m1(in+i, vl);
        vuint8m1_t packed = __riscv_vcompress_vm_u8m1(v, keep, vl);
        size_t used = __riscv_vcpop_m_b8(keep, vl);
        __riscv_vse8_v_u8m1(out, packed, used);
        out += used;
        i += vl;
    }
}
#endif
#endif
