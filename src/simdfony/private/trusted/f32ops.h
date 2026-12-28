#ifndef SIMDFONY_V2_F32OPS_H
#define SIMDFONY_V2_F32OPS_H

#include <stddef.h>
#include <stdint.h>

/* Float32 axpy and dotFast kernels across x86-64 (SSE2, AVX2, AVX2+FMA,
   AVX-512F+FMA), Arm64 (NEON, Linux SVE), and RISC-V (RVV).
   Never apply `restrict` to axpy pointers: identical spans (y == x) are
   permitted by §5.1 and all vector/scalar iterations load before storing. */

#if defined(__x86_64__)
#include "probe.h"

static inline void sf_axpy_sse2(float *y, const float *x, float a, size_t n) {
    size_t i = 0;
    __m128 va = _mm_set1_ps(a);
    while (n - i >= 4u) {
        __m128 vx = _mm_loadu_ps(x + i);
        __m128 vy = _mm_loadu_ps(y + i);
        __m128 res = _mm_add_ps(vy, _mm_mul_ps(vx, va));
        _mm_storeu_ps(y + i, res);
        i += 4u;
    }
    while (i < n) {
        float xi = x[i];
        float yi = y[i];
        y[i] = yi + a * xi;
        ++i;
    }
}

static inline float sf_dot_sse2(const float *x, const float *y, size_t n) {
    size_t i = 0;
    __m128 acc = _mm_setzero_ps();
    while (n - i >= 4u) {
        __m128 vx = _mm_loadu_ps(x + i);
        __m128 vy = _mm_loadu_ps(y + i);
        acc = _mm_add_ps(acc, _mm_mul_ps(vx, vy));
        i += 4u;
    }
    float lanes[4];
    _mm_storeu_ps(lanes, acc);
    float sum = (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]);
    while (i < n) {
        sum += x[i] * y[i];
        ++i;
    }
    return sum;
}

static __attribute__((target(SF_TARGET_MID), noinline, unused))
void sf_axpy_avx2(float *y, const float *x, float a, size_t n) {
    size_t i = 0;
    __m256 va = _mm256_set1_ps(a);
    while (n - i >= 8u) {
        __m256 vx = _mm256_loadu_ps(x + i);
        __m256 vy = _mm256_loadu_ps(y + i);
        __m256 res = _mm256_add_ps(vy, _mm256_mul_ps(vx, va));
        _mm256_storeu_ps(y + i, res);
        i += 8u;
    }
    while (i < n) {
        float xi = x[i];
        float yi = y[i];
        y[i] = yi + a * xi;
        ++i;
    }
}

static __attribute__((target(SF_TARGET_MID ",fma"), noinline, unused))
void sf_axpy_avx2_fma(float *y, const float *x, float a, size_t n) {
    size_t i = 0;
    __m256 va = _mm256_set1_ps(a);
    while (n - i >= 8u) {
        __m256 vx = _mm256_loadu_ps(x + i);
        __m256 vy = _mm256_loadu_ps(y + i);
        __m256 res = _mm256_fmadd_ps(vx, va, vy);
        _mm256_storeu_ps(y + i, res);
        i += 8u;
    }
    while (i < n) {
        float xi = x[i];
        float yi = y[i];
        y[i] = yi + a * xi;
        ++i;
    }
}

static __attribute__((target(SF_TARGET_WIDE ",fma"), noinline, unused))
void sf_axpy_avx512(float *y, const float *x, float a, size_t n) {
    size_t i = 0;
    __m512 va = _mm512_set1_ps(a);
    while (n - i >= 16u) {
        __m512 vx = _mm512_loadu_ps(x + i);
        __m512 vy = _mm512_loadu_ps(y + i);
        __m512 res = _mm512_fmadd_ps(vx, va, vy);
        _mm512_storeu_ps(y + i, res);
        i += 16u;
    }
    while (i < n) {
        float xi = x[i];
        float yi = y[i];
        y[i] = yi + a * xi;
        ++i;
    }
}

static __attribute__((target(SF_TARGET_MID), noinline, unused))
float sf_dot_avx2(const float *x, const float *y, size_t n) {
    size_t i = 0;
    __m256 acc = _mm256_setzero_ps();
    while (n - i >= 8u) {
        __m256 vx = _mm256_loadu_ps(x + i);
        __m256 vy = _mm256_loadu_ps(y + i);
        acc = _mm256_add_ps(acc, _mm256_mul_ps(vx, vy));
        i += 8u;
    }
    float lanes[8];
    _mm256_storeu_ps(lanes, acc);
    float sum = ((lanes[0] + lanes[1]) + (lanes[2] + lanes[3])) +
                ((lanes[4] + lanes[5]) + (lanes[6] + lanes[7]));
    while (i < n) {
        sum += x[i] * y[i];
        ++i;
    }
    return sum;
}

static __attribute__((target(SF_TARGET_MID ",fma"), noinline, unused))
float sf_dot_avx2_fma(const float *x, const float *y, size_t n) {
    size_t i = 0;
    __m256 acc = _mm256_setzero_ps();
    while (n - i >= 8u) {
        __m256 vx = _mm256_loadu_ps(x + i);
        __m256 vy = _mm256_loadu_ps(y + i);
        acc = _mm256_fmadd_ps(vx, vy, acc);
        i += 8u;
    }
    float lanes[8];
    _mm256_storeu_ps(lanes, acc);
    float sum = ((lanes[0] + lanes[1]) + (lanes[2] + lanes[3])) +
                ((lanes[4] + lanes[5]) + (lanes[6] + lanes[7]));
    while (i < n) {
        sum += x[i] * y[i];
        ++i;
    }
    return sum;
}

static __attribute__((target(SF_TARGET_WIDE ",fma"), noinline, unused))
float sf_dot_avx512(const float *x, const float *y, size_t n) {
    size_t i = 0;
    __m512 acc = _mm512_setzero_ps();
    while (n - i >= 16u) {
        __m512 vx = _mm512_loadu_ps(x + i);
        __m512 vy = _mm512_loadu_ps(y + i);
        acc = _mm512_fmadd_ps(vx, vy, acc);
        i += 16u;
    }
    float lanes[16];
    _mm512_storeu_ps(lanes, acc);
    float s0 = ((lanes[0] + lanes[1]) + (lanes[2] + lanes[3])) +
               ((lanes[4] + lanes[5]) + (lanes[6] + lanes[7]));
    float s1 = ((lanes[8] + lanes[9]) + (lanes[10] + lanes[11])) +
               ((lanes[12] + lanes[13]) + (lanes[14] + lanes[15]));
    float sum = s0 + s1;
    while (i < n) {
        sum += x[i] * y[i];
        ++i;
    }
    return sum;
}

#elif defined(__aarch64__)

#if defined(__ARM_NEON) || defined(__ARM_NEON__)
#include <arm_neon.h>

static inline void sf_axpy_neon(float *y, const float *x, float a, size_t n) {
    size_t i = 0;
    float32x4_t va = vdupq_n_f32(a);
    while (n - i >= 4u) {
        float32x4_t vx = vld1q_f32(x + i);
        float32x4_t vy = vld1q_f32(y + i);
        float32x4_t res = vfmaq_f32(vy, vx, va);
        vst1q_f32(y + i, res);
        i += 4u;
    }
    while (i < n) {
        float xi = x[i];
        float yi = y[i];
        y[i] = yi + a * xi;
        ++i;
    }
}

static inline float sf_dot_neon(const float *x, const float *y, size_t n) {
    size_t i = 0;
    float32x4_t acc = vdupq_n_f32(0.0f);
    while (n - i >= 4u) {
        float32x4_t vx = vld1q_f32(x + i);
        float32x4_t vy = vld1q_f32(y + i);
        acc = vfmaq_f32(acc, vx, vy);
        i += 4u;
    }
    float sum = vaddvq_f32(acc);
    while (i < n) {
        sum += x[i] * y[i];
        ++i;
    }
    return sum;
}
#else
static inline void sf_axpy_neon(float *y, const float *x, float a, size_t n) {
    for (size_t i = 0; i < n; ++i) {
        float xi = x[i];
        float yi = y[i];
        y[i] = yi + a * xi;
    }
}

static inline float sf_dot_neon(const float *x, const float *y, size_t n) {
    float sum = 0.0f;
    for (size_t i = 0; i < n; ++i) {
        sum += x[i] * y[i];
    }
    return sum;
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
#define SF_F32_SVE "sve"
#else
#define SF_F32_SVE "+sve"
#endif
#include <arm_sve.h>

static __attribute__((target(SF_F32_SVE), noinline, unused))
void sf_axpy_sve(float *y, const float *x, float a, size_t n) {
    for (size_t i = 0; i < n; i += svcntw()) {
        svbool_t active = svwhilelt_b32_u64((uint64_t)i, (uint64_t)n);
        svfloat32_t vx = svld1_f32(active, x + i);
        svfloat32_t vy = svld1_f32(active, y + i);
        svfloat32_t res = svmla_n_f32_m(active, vy, vx, a);
        svst1_f32(active, y + i, res);
    }
}

static __attribute__((target(SF_F32_SVE), noinline, unused))
float sf_dot_sve(const float *x, const float *y, size_t n) {
    svfloat32_t acc = svdup_n_f32(0.0f);
    for (size_t i = 0; i < n; i += svcntw()) {
        svbool_t active = svwhilelt_b32_u64((uint64_t)i, (uint64_t)n);
        svfloat32_t vx = svld1_f32(active, x + i);
        svfloat32_t vy = svld1_f32(active, y + i);
        acc = svmla_f32_m(active, acc, vx, vy);
    }
    return svaddv_f32(svptrue_b32(), acc);
}
#undef SF_F32_SVE
#endif /* __linux__ && SF_ENABLE_SVE */

#elif defined(__riscv_vector) && __riscv_v_elen_fp >= 32
#include <riscv_vector.h>

static inline void sf_axpy_rvv(float *y, const float *x, float a, size_t n) {
    size_t i = 0;
    while (i < n) {
        size_t vl = __riscv_vsetvl_e32m1(n - i);
        vfloat32m1_t vx = __riscv_vle32_v_f32m1(x + i, vl);
        vfloat32m1_t vy = __riscv_vle32_v_f32m1(y + i, vl);
        vfloat32m1_t res = __riscv_vfmacc_vf_f32m1(vy, a, vx, vl);
        __riscv_vse32_v_f32m1(y + i, res, vl);
        i += vl;
    }
}

static inline float sf_dot_rvv(const float *x, const float *y, size_t n) {
    size_t width = __riscv_vsetvlmax_e32m1();
    vfloat32m1_t zero = __riscv_vfmv_v_f_f32m1(0.0f, width);
    vfloat32m1_t acc = zero;
    size_t i = 0;
    while (i < n) {
        size_t vl = __riscv_vsetvl_e32m1(n - i);
        /* vl may shrink before the final iteration: preserve inactive lanes via _tu. */
        vfloat32m1_t vx = __riscv_vle32_v_f32m1(x + i, vl);
        vfloat32m1_t vy = __riscv_vle32_v_f32m1(y + i, vl);
        acc = __riscv_vfmacc_vv_f32m1_tu(acc, vx, vy, vl);
        i += vl;
    }
    vfloat32m1_t sum = __riscv_vfredusum_vs_f32m1_f32m1(acc, zero, width);
    return __riscv_vfmv_f_s_f32m1_f32(sum);
}

#endif

#endif
