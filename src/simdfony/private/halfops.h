#ifndef SIMDFONY_HALFOPS_H
#define SIMDFONY_HALFOPS_H
#include <stddef.h>
#include <stdint.h>
/* F16C alone only converts. Keep actual FP16 instructions out of the
   baseline TU, and do not touch the SIMD arguments until after the gate. */
/* Older Clang headers hide the intrinsics before a function's target
   attribute takes effect. Keep the integer reference available instead. */
#if defined(__clang__)
#define SF_HAS_FP16_INTRINSICS (__clang_major__ >= 16)
#elif defined(__GNUC__)
#define SF_HAS_FP16_INTRINSICS (__GNUC__ >= 12)
#else
#define SF_HAS_FP16_INTRINSICS 0
#endif
#if SF_HAS_FP16_INTRINSICS && defined(__x86_64__)
#include "targets.h"
#define SF_PH_TARGET SF_WIDE ",avx512vl,avx512fp16"
static inline int sf_has_half_ops(void) {
    static int cached;
    int v = __atomic_load_n(&cached, __ATOMIC_RELAXED);
    if (!v) {
        unsigned a,b,c,d;
        v = (sf_x86_width() == 64 && __get_cpuid_count(7,0,&a,&b,&c,&d) &&
             (b & bit_AVX512VL) && (d & (1u<<23))) ? 1 : -1;
        __atomic_store_n(&cached, v, __ATOMIC_RELAXED);
    }
    return v > 0;
}
static __attribute__((target(SF_PH_TARGET)))
size_t sf_half_ops(const uint16_t *a, const uint16_t *b, uint16_t *dst, size_t n, int op) {
    size_t i = 0;
    for (; i+8 <= n; i+=8) {
        __m128h x = _mm_loadu_ph(a+i), y = _mm_loadu_ph(b+i);
        __m128h z = op == 0 ? _mm_add_ph(x,y) : op == 1 ? _mm_sub_ph(x,y) :
                    op == 2 ? _mm_mul_ph(x,y) : _mm_div_ph(x,y);
        _mm_storeu_ph(dst+i, z);
    }
    return i;
}
#elif SF_HAS_FP16_INTRINSICS && defined(__aarch64__) && defined(__linux__) && defined(__ARM_NEON)
#include <arm_neon.h>
#include <sys/auxv.h>
static inline int sf_has_half_ops(void) {
    /* Linux arm64 HWCAP_ASIMDHP */
    return (getauxval(AT_HWCAP) & (1UL << 10)) != 0;
}
#if defined(__clang__)
static __attribute__((target("+fp16")))
#else
/* Match GCC 12's always_inline definitions in arm_neon.h. */
static __attribute__((target("arch=armv8.2-a+fp16")))
#endif
size_t sf_half_ops(const uint16_t *a, const uint16_t *b, uint16_t *dst, size_t n, int op) {
    size_t i = 0;
    for (; i+8 <= n; i+=8) {
        float16x8_t x = vreinterpretq_f16_u16(vld1q_u16(a+i));
        float16x8_t y = vreinterpretq_f16_u16(vld1q_u16(b+i));
        float16x8_t z = op == 0 ? vaddq_f16(x,y) : op == 1 ? vsubq_f16(x,y) :
                        op == 2 ? vmulq_f16(x,y) : vdivq_f16(x,y);
        vst1q_u16(dst+i, vreinterpretq_u16_f16(z));
    }
    return i;
}
#else
static inline int sf_has_half_ops(void) { return 0; }
static inline size_t sf_half_ops(const uint16_t *a, const uint16_t *b, uint16_t *dst, size_t n, int op) {
    (void)a; (void)b; (void)dst; (void)n; (void)op;
    return 0;
}
#endif
#undef SF_HAS_FP16_INTRINSICS
#endif
