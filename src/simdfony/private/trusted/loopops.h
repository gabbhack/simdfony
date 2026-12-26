#ifndef SIMDFONY_V2_LOOPOPS_H
#define SIMDFONY_V2_LOOPOPS_H
#include <stddef.h>
#include <stdint.h>

/* Scalable loop operations (SVE on AArch64 Linux, RVV on RISC-V with V+FP32).
   The target applies to the whole generated loop, never to its dispatcher.
   Sizeless C types remain strictly local inside the generated loop body. */
#if defined(__aarch64__)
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
#define SF_LOOP_TARGET "sve"
#else
#define SF_LOOP_TARGET "+sve"
#endif
#include <arm_sve.h>

typedef svfloat32_t sf_lanes_f32;
#define sf_loop_mask(n) svwhilelt_b32_u64(0, (n))
static inline __attribute__((target(SF_LOOP_TARGET))) size_t sf_step(size_t left) {
    size_t width = svcntw();
    return left < width ? left : width;
}
#define sf_read(n, ptr)     svld1_f32(sf_loop_mask(n), (ptr))
#define sf_write(n, ptr, v) svst1_f32(sf_loop_mask(n), (ptr), (v))
#define sf_fill(n, x)       svdup_n_f32(x)
#define sf_plus(n, a, b)    svadd_f32_x(sf_loop_mask(n), (a), (b))
#define sf_minus(n, a, b)   svsub_f32_x(sf_loop_mask(n), (a), (b))
#define sf_times(n, a, b)   svmul_f32_x(sf_loop_mask(n), (a), (b))
#define sf_ratio(n, a, b)   svdiv_f32_x(sf_loop_mask(n), (a), (b))
#define sf_negate(n, a)     svneg_f32_x(sf_loop_mask(n), (a))

#elif defined(__riscv_vector) && __riscv_v_elen_fp >= 32
#include <riscv_vector.h>

typedef vfloat32m1_t sf_lanes_f32;
#define sf_step(left)       __riscv_vsetvl_e32m1(left)
#define sf_read(n, ptr)     __riscv_vle32_v_f32m1((ptr), (n))
#define sf_write(n, ptr, v) __riscv_vse32_v_f32m1((ptr), (v), (n))
#define sf_fill(n, x)       __riscv_vfmv_v_f_f32m1((x), (n))
#define sf_plus(n, a, b)    __riscv_vfadd_vv_f32m1((a), (b), (n))
#define sf_minus(n, a, b)   __riscv_vfsub_vv_f32m1((a), (b), (n))
#define sf_times(n, a, b)   __riscv_vfmul_vv_f32m1((a), (b), (n))
#define sf_ratio(n, a, b)   __riscv_vfdiv_vv_f32m1((a), (b), (n))
#define sf_negate(n, a)     __riscv_vfneg_v_f32m1((a), (n))

#else
#error "Use AArch64 Linux or RISC-V with V and FP32 enabled in the C compiler"
#endif

#endif
