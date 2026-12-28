#ifndef SIMDFONY_V2_PROBE_H
#define SIMDFONY_V2_PROBE_H

#include <stdint.h>
#include <stddef.h>

/* Clang 19-21 can disable EVEX-512 separately (e.g. Zig -mcpu=baseline). */
#if defined(__clang__) && __clang_major__ >= 19 && __clang_major__ <= 21
#define SF_TARGET_WIDE "avx2,avx512f,avx512bw,evex512"
#else
#define SF_TARGET_WIDE "avx2,avx512f,avx512bw"
#endif
#define SF_TARGET_MID   "avx2"
#define SF_TARGET_VBMI2 SF_TARGET_WIDE ",avx512vbmi2"
#define SF_TARGET_FP16  SF_TARGET_WIDE ",avx512vl,avx512fp16"

/* Bit positions MUST match `Feature` in src/simdfony/private/facts.nim.
   Verified by single-bit C <-> Nimony fixture tests in tests/t2_plans.nim.
   Vector length (VL) is NEVER stored in cached feature bits. */
enum sf_probe_bit {
    SF_FEAT_SSE2        = 1u << 0,
    SF_FEAT_SSSE3       = 1u << 1,
    SF_FEAT_POPCNT      = 1u << 2,
    SF_FEAT_AVX2        = 1u << 3,
    SF_FEAT_FMA         = 1u << 4,
    SF_FEAT_F16C        = 1u << 5,
    SF_FEAT_AVX512F     = 1u << 6,
    SF_FEAT_AVX512BW    = 1u << 7,
    SF_FEAT_AVX512VBMI2 = 1u << 8,
    SF_FEAT_AVX512FP16  = 1u << 9,
    SF_FEAT_NEON        = 1u << 10,
    SF_FEAT_ASIMDHP     = 1u << 11,
    SF_FEAT_SVE         = 1u << 12,
    SF_FEAT_RVV         = 1u << 13
};

#define SF_PROBE_DONE (1u << 31)

/* Returns the exact C bitmask for enum index 0..13 (for C <-> Nimony mapping fixtures). */
static inline uint32_t sf_probe_bit_value(uint32_t idx) {
    switch (idx) {
        case 0:  return SF_FEAT_SSE2;
        case 1:  return SF_FEAT_SSSE3;
        case 2:  return SF_FEAT_POPCNT;
        case 3:  return SF_FEAT_AVX2;
        case 4:  return SF_FEAT_FMA;
        case 5:  return SF_FEAT_F16C;
        case 6:  return SF_FEAT_AVX512F;
        case 7:  return SF_FEAT_AVX512BW;
        case 8:  return SF_FEAT_AVX512VBMI2;
        case 9:  return SF_FEAT_AVX512FP16;
        case 10: return SF_FEAT_NEON;
        case 11: return SF_FEAT_ASIMDHP;
        case 12: return SF_FEAT_SVE;
        case 13: return SF_FEAT_RVV;
        default: return 0u;
    }
}

/* Pure x86-64 feature decoder from CPUID.1:ECX, CPUID.7.0:EBX/ECX/EDX and XCR0.
   Keep register acquisition separate so any host can test raw bit combinations.
   Preserves exact §6.3 rules:
   - SSSE3 (ECX[9]) and POPCNT (ECX[23]) independently
   - OSXSAVE (ECX[27]), AVX (ECX[28]), and (XCR0 & 0x6) == 0x6 before AVX/FMA/F16C
   - AVX2 requires POPCNT + CPUID.7.0:EBX[5]
   - Wide AVX-512 requires (XCR0 & 0xe0) == 0xe0 + FMA + AVX512F (EBX[16])
   - BW requires AVX512BW (EBX[30])
   - VBMI2 requires BW + CPUID.7.0:ECX[6] (not VBMI at ECX[1])
   - FP16 arithmetic requires BW + AVX512VL (EBX[31]) + CPUID.7.0:EDX[23] */
static inline uint32_t sf_decode_x86_features(
        uint32_t c1, uint32_t b7, uint32_t c7, uint32_t d7, uint64_t xcr0) {
    uint32_t usable = SF_FEAT_SSE2;
    if (c1 & (1u << 9))  usable |= SF_FEAT_SSSE3;
    if (c1 & (1u << 23)) usable |= SF_FEAT_POPCNT;
    if (!(c1 & (1u << 27)) || !(c1 & (1u << 28)) || (xcr0 & 6u) != 6u) {
        return usable;
    }
    if (c1 & (1u << 12)) usable |= SF_FEAT_FMA;
    if (c1 & (1u << 29)) usable |= SF_FEAT_F16C;
    /* Compilers may emit POPCNT for AVX2; a hypervisor can mask it. */
    if (!(usable & SF_FEAT_POPCNT) || !(b7 & (1u << 5))) {
        return usable;
    }
    usable |= SF_FEAT_AVX2;
    if ((xcr0 & 0xe0u) != 0xe0u || !(usable & SF_FEAT_FMA) || !(b7 & (1u << 16))) {
        return usable;
    }
    usable |= SF_FEAT_AVX512F;
    if (!(b7 & (1u << 30))) {
        return usable;
    }
    usable |= SF_FEAT_AVX512BW;
    if (c7 & (1u << 6)) {
        usable |= SF_FEAT_AVX512VBMI2; /* CPUID.7.0:ECX[6], not VBMI */
    }
    if ((b7 & (1u << 31)) && (d7 & (1u << 23))) {
        usable |= SF_FEAT_AVX512FP16;  /* AVX512VL + AVX512_FP16 */
    }
    return usable;
}

/* Pure Arm64 HWCAP feature decoder:
   - NEON requires compile-time NEON availability
   - ASIMDHP requires NEON + Linux HWCAP_ASIMDHP (bit 10)
   - SVE requires Linux HWCAP_SVE (bit 22); checked before any SVE instruction or VL query. */
static inline uint32_t sf_decode_arm64_features(
        int has_neon, uint64_t hwcap, int allow_sve) {
    uint32_t usable = 0u;
    if (has_neon) {
        usable |= SF_FEAT_NEON;
        if (hwcap & (UINT64_C(1) << 10)) usable |= SF_FEAT_ASIMDHP;
    }
    if (allow_sve && (hwcap & (UINT64_C(1) << 22))) {
        usable |= SF_FEAT_SVE;
    }
    return usable;
}

#if defined(__x86_64__)
#include <immintrin.h>
#include <cpuid.h>

/* Do not depend on libgcc's __cpu_model (absent from some musl toolchains).
   Only execute XGETBV after CPUID confirms OSXSAVE and AVX. */
static __attribute__((target("xsave"), noinline, unused)) uint64_t sf_read_xcr0(void) {
    return _xgetbv(0);
}

static inline uint32_t sf_probe_uncached(void) {
    unsigned a = 0, b = 0, c1 = 0, d = 0;
    unsigned b7 = 0, c7 = 0, d7 = 0;
    if (!__get_cpuid(1, &a, &b, &c1, &d)) return SF_FEAT_SSE2;
    uint64_t xcr0 = ((c1 & (1u << 27)) && (c1 & (1u << 28))) ? sf_read_xcr0() : 0u;
    if ((xcr0 & 6u) == 6u && (c1 & (1u << 23))) {
        if (!__get_cpuid_count(7, 0, &a, &b7, &c7, &d7)) {
            b7 = c7 = d7 = 0;
        }
    }
    return sf_decode_x86_features(c1, b7, c7, d7, xcr0);
}
#elif defined(__aarch64__)
#if defined(__linux__) && (!defined(__STDC_HOSTED__) || __STDC_HOSTED__)
#include <sys/auxv.h>
#endif
static inline uint32_t sf_probe_uncached(void) {
#if defined(__ARM_NEON) || defined(__ARM_NEON__)
    const int has_neon = 1;
#else
    const int has_neon = 0;
#endif
#if defined(__linux__) && (!defined(__STDC_HOSTED__) || __STDC_HOSTED__)
    const uint64_t hwcap = (uint64_t)getauxval(AT_HWCAP);
#else
    const uint64_t hwcap = 0u;
#endif
    return sf_decode_arm64_features(has_neon, hwcap, 1);
}
#elif defined(__riscv_vector) && __riscv_v_elen_fp >= 32
static inline uint32_t sf_probe_uncached(void) {
    return SF_FEAT_RVV;
}
#else
static inline uint32_t sf_probe_uncached(void) {
    return 0u;
}
#endif

static inline uint32_t sf_probe_features(void) {
    static uint32_t cached;
    uint32_t v = __atomic_load_n(&cached, __ATOMIC_RELAXED);
    if (!(v & SF_PROBE_DONE)) {
        v = sf_probe_uncached() | SF_PROBE_DONE;
        __atomic_store_n(&cached, v, __ATOMIC_RELAXED);
    }
    return v & ~SF_PROBE_DONE;
}

#endif
