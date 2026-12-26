#ifndef SIMDFONY_V2_HALFOPS_H
#define SIMDFONY_V2_HALFOPS_H

/* Binary16 hardware conversions (F16C / NEON) and arithmetic (AVX-512 FP16+VL /
   AArch64 ASIMDHP) are strictly separate capabilities (§5.3, §6.3).
   Static helpers perform zero runtime probing; runtime-dispatched slice helpers
   are called at most once per slice outside any per-pack loop. */
#include <stddef.h>
#include <stdint.h>

#if defined(__clang__)
#define SF_HAS_FP16_INTRINSICS (__clang_major__ >= 16)
#elif defined(__GNUC__)
#define SF_HAS_FP16_INTRINSICS (__GNUC__ >= 12)
#else
#define SF_HAS_FP16_INTRINSICS 0
#endif

#if defined(__x86_64__)
#include <immintrin.h>
#include <cpuid.h>

#if defined(__clang__) && __clang_major__ >= 19 && __clang_major__ <= 21
#define SF_HALF_WIDE "avx2,avx512f,avx512bw,evex512"
#else
#define SF_HALF_WIDE "avx2,avx512f,avx512bw"
#endif
#define SF_HALF_PH_TARGET SF_HALF_WIDE ",avx512vl,avx512fp16"

static __attribute__((target("xsave"), unused)) uint64_t sf_half_xcr0(void) {
    return _xgetbv(0);
}

/* F16C conversions only: OSXSAVE + AVX + XCR0[2:1] + CPUID.1:ECX[29]. */
static inline int sf_has_f16c_runtime(void) {
    static int cached;
    int v = __atomic_load_n(&cached, __ATOMIC_RELAXED);
    if (!v) {
        unsigned a, b, c1, d;
        int ok = 0;
        if (__get_cpuid(1, &a, &b, &c1, &d) &&
                (c1 & bit_OSXSAVE) && (c1 & bit_AVX) && (c1 & (1u << 29))) {
            if ((sf_half_xcr0() & 6u) == 6u) ok = 1;
        }
        v = ok ? 1 : -1;
        __atomic_store_n(&cached, v, __ATOMIC_RELAXED);
    }
    return v > 0;
}

static __attribute__((target("avx,f16c"), noinline, unused))
size_t sf_half_load_f16c(const uint16_t *src, float *dst, size_t n) {
    size_t i = 0;
    for (; i + 8 <= n; i += 8)
        _mm256_storeu_ps(dst + i, _mm256_cvtph_ps(_mm_loadu_si128((const __m128i_u *)(src + i))));
    if (i + 4 <= n) {
        _mm_storeu_ps(dst + i, _mm_cvtph_ps(_mm_loadl_epi64((const __m128i_u *)(src + i))));
        i += 4;
    }
    return i;
}

static __attribute__((target("avx,f16c"), noinline, unused))
size_t sf_half_store_f16c(const float *src, uint16_t *dst, size_t n) {
    size_t i = 0;
    for (; i + 8 <= n; i += 8)
        _mm_storeu_si128((__m128i_u *)(dst + i), _mm256_cvtps_ph(_mm256_loadu_ps(src + i), 0));
    if (i + 4 <= n) {
        _mm_storel_epi64((__m128i_u *)(dst + i), _mm_cvtps_ph(_mm_loadu_ps(src + i), 0));
        i += 4;
    }
    return i;
}

#if SF_HAS_FP16_INTRINSICS
/* AVX-512 FP16 + VL requires full wide OS state, FMA, POPCNT, AVX2, AVX512F, BW, VL, FP16. */
static inline int sf_has_half_ops_runtime(void) {
    static int cached;
    int v = __atomic_load_n(&cached, __ATOMIC_RELAXED);
    if (!v) {
        unsigned a, b, c1, d, b7, c7, d7;
        int ok = 0;
        if (__get_cpuid(1, &a, &b, &c1, &d) &&
                (c1 & bit_OSXSAVE) && (c1 & bit_AVX) && (c1 & bit_POPCNT) && (c1 & bit_FMA)) {
            uint64_t xcr0 = sf_half_xcr0();
            if ((xcr0 & 0xe6u) == 0xe6u && __get_cpuid_count(7, 0, &a, &b7, &c7, &d7)) {
                if ((b7 & bit_AVX2) && (b7 & bit_AVX512F) && (b7 & bit_AVX512BW) &&
                        (b7 & bit_AVX512VL) && (d7 & (1u << 23))) {
                    ok = 1;
                }
            }
        }
        v = ok ? 1 : -1;
        __atomic_store_n(&cached, v, __ATOMIC_RELAXED);
    }
    return v > 0;
}

static __attribute__((target(SF_HALF_PH_TARGET), noinline, unused))
size_t sf_half_ops_runtime(const uint16_t *a, const uint16_t *b, uint16_t *dst, size_t n, int op) {
    size_t i = 0;
    for (; i + 8 <= n; i += 8) {
        __m128h x = _mm_loadu_ph(a + i), y = _mm_loadu_ph(b + i);
        __m128h z = op == 0 ? _mm_add_ph(x, y) : op == 1 ? _mm_sub_ph(x, y) :
                    op == 2 ? _mm_mul_ph(x, y) : _mm_div_ph(x, y);
        _mm_storeu_ph(dst + i, z);
    }
    return i;
}
#else
static inline int sf_has_half_ops_runtime(void) { return 0; }
static inline size_t sf_half_ops_runtime(const uint16_t *a, const uint16_t *b, uint16_t *dst, size_t n, int op) {
    (void)a; (void)b; (void)dst; (void)n; (void)op;
    return 0;
}
#endif

static inline size_t sf_half_ops_static(const uint16_t *a, const uint16_t *b, uint16_t *dst, size_t n, int op) {
#if SF_HAS_FP16_INTRINSICS && defined(__AVX512FP16__) && defined(__AVX512VL__)
    size_t i = 0;
    for (; i + 8 <= n; i += 8) {
        __m128h x = _mm_loadu_ph(a + i), y = _mm_loadu_ph(b + i);
        __m128h z = op == 0 ? _mm_add_ph(x, y) : op == 1 ? _mm_sub_ph(x, y) :
                    op == 2 ? _mm_mul_ph(x, y) : _mm_div_ph(x, y);
        _mm_storeu_ph(dst + i, z);
    }
    return i;
#else
    (void)a; (void)b; (void)dst; (void)n; (void)op;
    return 0;
#endif
}

#elif defined(__aarch64__) && defined(__ARM_NEON)
#include <arm_neon.h>

static inline int sf_has_f16c_runtime(void) { return 1; }

static inline size_t sf_half_load_f16c(const uint16_t *src, float *dst, size_t n) {
    size_t i = 0;
    for (; i + 4 <= n; i += 4)
        vst1q_f32(dst + i, vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(src + i))));
    return i;
}

static inline size_t sf_half_store_f16c(const float *src, uint16_t *dst, size_t n) {
    size_t i = 0;
    for (; i + 4 <= n; i += 4)
        vst1_u16(dst + i, vreinterpret_u16_f16(vcvt_f16_f32(vld1q_f32(src + i))));
    return i;
}

#if SF_HAS_FP16_INTRINSICS && defined(__linux__) && (!defined(__STDC_HOSTED__) || __STDC_HOSTED__)
#include <sys/auxv.h>
static inline int sf_has_half_ops_runtime(void) {
    static int cached;
    int v = __atomic_load_n(&cached, __ATOMIC_RELAXED);
    if (!v) {
        /* Linux arm64 HWCAP_ASIMDHP (bit 10), separate from baseline NEON. */
        v = ((getauxval(AT_HWCAP) & (1UL << 10)) != 0) ? 1 : -1;
        __atomic_store_n(&cached, v, __ATOMIC_RELAXED);
    }
    return v > 0;
}
#if defined(__clang__)
static __attribute__((target("+fp16"), noinline, unused))
#else
static __attribute__((target("arch=armv8.2-a+fp16"), noinline, unused))
#endif
size_t sf_half_ops_runtime(const uint16_t *a, const uint16_t *b, uint16_t *dst, size_t n, int op) {
    size_t i = 0;
    for (; i + 8 <= n; i += 8) {
        float16x8_t x = vreinterpretq_f16_u16(vld1q_u16(a + i));
        float16x8_t y = vreinterpretq_f16_u16(vld1q_u16(b + i));
        float16x8_t z = op == 0 ? vaddq_f16(x, y) : op == 1 ? vsubq_f16(x, y) :
                        op == 2 ? vmulq_f16(x, y) : vdivq_f16(x, y);
        vst1q_u16(dst + i, vreinterpretq_u16_f16(z));
    }
    return i;
}
#else
static inline int sf_has_half_ops_runtime(void) { return 0; }
static inline size_t sf_half_ops_runtime(const uint16_t *a, const uint16_t *b, uint16_t *dst, size_t n, int op) {
    (void)a; (void)b; (void)dst; (void)n; (void)op;
    return 0;
}
#endif

static inline size_t sf_half_ops_static(const uint16_t *a, const uint16_t *b, uint16_t *dst, size_t n, int op) {
#if SF_HAS_FP16_INTRINSICS && defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
    size_t i = 0;
    for (; i + 8 <= n; i += 8) {
        float16x8_t x = vreinterpretq_f16_u16(vld1q_u16(a + i));
        float16x8_t y = vreinterpretq_f16_u16(vld1q_u16(b + i));
        float16x8_t z = op == 0 ? vaddq_f16(x, y) : op == 1 ? vsubq_f16(x, y) :
                        op == 2 ? vmulq_f16(x, y) : vdivq_f16(x, y);
        vst1q_u16(dst + i, vreinterpretq_u16_f16(z));
    }
    return i;
#else
    (void)a; (void)b; (void)dst; (void)n; (void)op;
    return 0;
#endif
}

#else
static inline int sf_has_f16c_runtime(void) { return 0; }
static inline int sf_has_half_ops_runtime(void) { return 0; }
static inline size_t sf_half_load_f16c(const uint16_t *src, float *dst, size_t n) {
    (void)src; (void)dst; (void)n; return 0;
}
static inline size_t sf_half_store_f16c(const float *src, uint16_t *dst, size_t n) {
    (void)src; (void)dst; (void)n; return 0;
}
static inline size_t sf_half_ops_runtime(const uint16_t *a, const uint16_t *b, uint16_t *dst, size_t n, int op) {
    (void)a; (void)b; (void)dst; (void)n; (void)op; return 0;
}
static inline size_t sf_half_ops_static(const uint16_t *a, const uint16_t *b, uint16_t *dst, size_t n, int op) {
    (void)a; (void)b; (void)dst; (void)n; (void)op; return 0;
}
#endif

#undef SF_HAS_FP16_INTRINSICS
#endif
