#ifndef SIMDFONY_V2_HALF_H
#define SIMDFONY_V2_HALF_H

/* Static-only binary16 <-> binary32 conversions using compiler ISA macros only.
   Zero runtime CPU probing inside Pack value conversions (§4.2, §6.3). */
#include <stddef.h>
#include <stdint.h>
#if defined(__F16C__)
#include <immintrin.h>
#elif defined(__aarch64__) && (defined(__ARM_NEON) || defined(__ARM_NEON__))
#include <arm_neon.h>
#endif

static inline size_t sf_half_load_static(const uint16_t *src, float *dst, size_t n) {
    size_t i = 0;
#if defined(__F16C__)
    for (; i + 8 <= n; i += 8)
        _mm256_storeu_ps(dst + i, _mm256_cvtph_ps(_mm_loadu_si128((const __m128i_u *)(src + i))));
    if (i + 4 <= n) {
        _mm_storeu_ps(dst + i, _mm_cvtph_ps(_mm_loadl_epi64((const __m128i_u *)(src + i))));
        i += 4;
    }
#elif defined(__aarch64__) && (defined(__ARM_NEON) || defined(__ARM_NEON__))
    for (; i + 4 <= n; i += 4)
        vst1q_f32(dst + i, vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(src + i))));
#else
    (void)src; (void)dst; (void)n;
#endif
    return i;
}

static inline size_t sf_half_store_static(const float *src, uint16_t *dst, size_t n) {
    size_t i = 0;
#if defined(__F16C__)
    for (; i + 8 <= n; i += 8)
        _mm_storeu_si128((__m128i_u *)(dst + i), _mm256_cvtps_ph(_mm256_loadu_ps(src + i), 0));
    if (i + 4 <= n) {
        _mm_storel_epi64((__m128i_u *)(dst + i), _mm_cvtps_ph(_mm_loadu_ps(src + i), 0));
        i += 4;
    }
#elif defined(__aarch64__) && (defined(__ARM_NEON) || defined(__ARM_NEON__))
    for (; i + 4 <= n; i += 4)
        vst1_u16(dst + i, vreinterpret_u16_f16(vcvt_f16_f32(vld1q_f32(src + i))));
#else
    (void)src; (void)dst; (void)n;
#endif
    return i;
}
#endif
