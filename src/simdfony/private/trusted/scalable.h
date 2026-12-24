#ifndef SIMDFONY_SCALABLE_H
#define SIMDFONY_SCALABLE_H
#include <stddef.h>
#include <stdint.h>

/* The scalable registers are strictly local. No sizeless values pass through
   the Nimony ABI. In scan, both mode flags are constants at the call site. */
#if defined(__aarch64__)
/* A constant svcntb() can disagree with the actual predicated load width.
   GCC exposes SVE_BITS only inside an SVE target, even when the baseline
   TU specifies -msve-vector-bits=256. Restore the caller's target below. */
#if defined(__GNUC__) && !defined(__clang__)
#pragma GCC push_options
#pragma GCC target("+sve")
/* With a separate preprocessor GCC may defer this pragma to cc1. The
   baseline macros then say nothing about the width assumed by svcntb(). */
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
/* Target just these functions; the rest of the application remains baseline. */
#if defined(__clang__)
#define SF_SVE __attribute__((target("sve")))
#else
#define SF_SVE __attribute__((target("+sve")))
#endif
#include <arm_sve.h>
#if defined(__linux__)
#include <sys/auxv.h>
static inline int sf_has_vectors(void) {
    /* Linux arm64 HWCAP_SVE. Check before executing even CNTB. */
    return (getauxval(AT_HWCAP) & (1UL << 22)) != 0;
}
#else
#error "simdfonyScalable on Arm needs Linux HWCAP detection"
#endif
static inline SF_SVE size_t sf_vector_bytes(void) { return svcntb(); }
/* SVE COMPACT operates on 32/64-bit elements. Keep masks in logical
   little-endian lane order and never store a compacted inactive suffix. */
static SF_SVE void sf_compact_sve(uint8_t *dst, const uint8_t *src, size_t n, uint64_t bits) {
    for (size_t i = 0; i < n;) {
        size_t take = svcntw() < n-i ? svcntw() : n-i;
        if (take > 32) take = 32;
        svbool_t valid = svwhilelt_b32_u64(0, take);
        svuint32_t lane = svindex_u32(0, 1);
        svuint32_t flags = svlsr_u32_x(valid, svdup_u32((uint32_t)(bits >> i)), lane);
        svbool_t keep = svcmpne_n_u32(valid, svand_n_u32_x(valid, flags, 1), 0);
        svuint32_t packed = svcompact_u32(keep, svld1ub_u32(valid, src+i));
        size_t used = svcntp_b32(valid, keep);
        svst1b_u32(svwhilelt_b32_u64(0, used), dst, packed);
        dst += used;
        i += take;
    }
}

static inline SF_SVE ptrdiff_t sf_scan(const uint8_t *x, size_t n, uint8_t key,
                                int count, int high) {
    size_t i = 0, hits = 0;
    while (i < n) {
        svbool_t active = svwhilelt_b8_u64(i, n);
        svuint8_t v = svld1_u8(active, x+i);
        svbool_t match = high ? svcmpge_n_u8(active, v, 128)
                              : svcmpeq_n_u8(active, v, key);
        if (count) hits += svcntp_b8(active, match);
        else if (svptest_any(active, match))
            return (ptrdiff_t)(i + svcntp_b8(active, svbrkb_b_z(active, match)));
        i += svcntb();
    }
    return count ? (ptrdiff_t)hits : -1;
}

static inline SF_SVE float sf_dot(const float *x, const float *y, size_t n) {
    svfloat32_t acc = svdup_n_f32(0.f);
    for (size_t i = 0; i < n; i += svcntw()) {
        svbool_t active = svwhilelt_b32_u64(i, n);
        acc = svmla_f32_m(active, acc, svld1_f32(active, x+i), svld1_f32(active, y+i));
    }
    return svaddv_f32(svptrue_b32(), acc);
}

static inline SF_SVE void sf_axpy(float *y, const float *x, float scale, size_t n) {
    for (size_t i = 0; i < n; i += svcntw()) {
        svbool_t active = svwhilelt_b32_u64(i, n);
        svfloat32_t dst = svld1_f32(active, y+i);
        svst1_f32(active, y+i, svmla_n_f32_m(active, dst, svld1_f32(active, x+i), scale));
    }
}
#undef SF_SVE
#elif defined(__riscv_vector) && __riscv_v_elen_fp >= 32
#include <riscv_vector.h>
/* The complete RVV binary is compiled for V. */
static inline int sf_has_vectors(void) { return 1; }
static inline size_t sf_vector_bytes(void) { return __riscv_vsetvlmax_e8m1(); }

static inline ptrdiff_t sf_scan(const uint8_t *x, size_t n, uint8_t key,
                                int count, int high) {
    size_t i = 0, hits = 0;
    while (i < n) {
        size_t vl = __riscv_vsetvl_e8m1(n-i);
        vuint8m1_t v = __riscv_vle8_v_u8m1(x+i, vl);
        vbool8_t match = high ? __riscv_vmsgeu_vx_u8m1_b8(v, 128, vl)
                              : __riscv_vmseq_vx_u8m1_b8(v, key, vl);
        if (count) hits += __riscv_vcpop_m_b8(match, vl);
        else {
            ptrdiff_t first = __riscv_vfirst_m_b8(match, vl);
            if (first >= 0) return (ptrdiff_t)i + first;
        }
        i += vl;
    }
    return count ? (ptrdiff_t)hits : -1;
}

static inline float sf_dot(const float *x, const float *y, size_t n) {
    size_t width = __riscv_vsetvlmax_e32m1();
    vfloat32m1_t zero = __riscv_vfmv_v_f_f32m1(0.f, width);
    vfloat32m1_t acc = zero;
    size_t i = 0;
    while (i < n) {
        size_t vl = __riscv_vsetvl_e32m1(n-i);
        /* vl may shrink before the final iteration: preserve inactive sums. */
        acc = __riscv_vfmacc_vv_f32m1_tu(acc, __riscv_vle32_v_f32m1(x+i, vl),
                                         __riscv_vle32_v_f32m1(y+i, vl), vl);
        i += vl;
    }
    vfloat32m1_t sum = __riscv_vfredusum_vs_f32m1_f32m1(acc, zero, width);
    return __riscv_vfmv_f_s_f32m1_f32(sum);
}

static inline void sf_axpy(float *y, const float *x, float scale, size_t n) {
    size_t i = 0;
    while (i < n) {
        size_t vl = __riscv_vsetvl_e32m1(n-i);
        vfloat32m1_t dst = __riscv_vle32_v_f32m1(y+i, vl);
        vfloat32m1_t sum = __riscv_vfmacc_vf_f32m1(dst, scale, __riscv_vle32_v_f32m1(x+i, vl), vl);
        __riscv_vse32_v_f32m1(y+i, sum, vl);
        i += vl;
    }
}
#else
#error "Use AArch64 Linux or RISC-V with V and FP32 enabled in the C compiler"
#endif
#endif
