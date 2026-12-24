#ifndef SIMDFONY_TARGETS_H
#define SIMDFONY_TARGETS_H
#include <immintrin.h>
#include <stdint.h>
#include <stddef.h>
/* Clang 19–21 can disable EVEX-512 separately (e.g. Zig -mcpu=baseline). */
#if defined(__clang__) && __clang_major__ >= 19 && __clang_major__ <= 21
#define SF_WIDE "avx2,avx512f,avx512bw,evex512"
#else
#define SF_WIDE "avx2,avx512f,avx512bw"
#endif
#define SF_MID "avx2"
/* Do not depend on libgcc's __cpu_model (absent from some musl toolchains).
   Only execute XGETBV after the OS has enabled extended register state. */
#include <cpuid.h>
static __attribute__((target("xsave"))) uint64_t sf_xcr0(void) {
    return _xgetbv(0);
}
/* Flags describe usable target bundles, not merely CPUID bits. Keep their
   positions in sync with CpuFeature in capabilities.nim. */
enum sf_feature {
    SF_SSE2 = 1u, SF_SSSE3 = 2u, SF_POPCNT = 4u, SF_AVX2 = 8u,
    SF_FMA = 16u, SF_F16C = 32u, SF_AVX512F = 64u, SF_AVX512BW = 128u,
    SF_VBMI2 = 256u
};
/* Keep register acquisition separate so a baseline host can test raw
   CPUID.1:ECX and CPUID.7.0:EBX/ECX combinations with synthetic XCR0. */
static inline unsigned sf_decode_features(unsigned c1, unsigned b7, unsigned c7, uint64_t xcr0) {
    unsigned usable = SF_SSE2;
    if (c1 & bit_SSSE3) usable |= SF_SSSE3;
    if (c1 & bit_POPCNT) usable |= SF_POPCNT;
    if (!(c1 & bit_OSXSAVE) || !(c1 & bit_AVX) || (xcr0 & 6) != 6) return usable;
    if (c1 & bit_FMA) usable |= SF_FMA;
    if (c1 & (1u << 29)) usable |= SF_F16C;
    /* Compilers may emit POPCNT for AVX2. A hypervisor can mask it. */
    if (!(usable & SF_POPCNT) || !(b7 & bit_AVX2)) return usable;
    usable |= SF_AVX2;
    if ((xcr0 & 0xe0) != 0xe0 || !(usable & SF_FMA) || !(b7 & bit_AVX512F)) return usable;
    usable |= SF_AVX512F;
    if (!(b7 & bit_AVX512BW)) return usable;
    usable |= SF_AVX512BW;
    if (c7 & (1u << 6)) usable |= SF_VBMI2; /* CPUID.7.0:ECX[6], not VBMI */
    return usable;
}
static unsigned sf_probe_features(void) {
    unsigned a, b, c1, d, b7, c7;
    if (!__get_cpuid(1, &a, &b, &c1, &d)) return SF_SSE2;
    uint64_t xcr0 = (c1 & bit_OSXSAVE) && (c1 & bit_AVX) ? sf_xcr0() : 0;
    if ((xcr0 & 6) != 6 || !(c1 & bit_POPCNT) ||
            !__get_cpuid_count(7, 0, &a, &b7, &c7, &d)) {
        b7 = c7 = 0;
    }
    return sf_decode_features(c1, b7, c7, xcr0);
}
static inline unsigned sf_x86_features(void) {
    static unsigned cached;
    unsigned features = __atomic_load_n(&cached, __ATOMIC_RELAXED);
    if (!features) {
        features = sf_probe_features();
        __atomic_store_n(&cached, features, __ATOMIC_RELAXED);
    }
    return features;
}
static inline int sf_x86_width(void) {
    unsigned features = sf_x86_features();
    return (features & SF_AVX512BW) ? 64 : (features & SF_AVX2) ? 32 : 16;
}

static inline __attribute__((target(SF_MID)))
uint64_t sf_mask32(const void *a, const void *b, int ge) {
    __m256i x = _mm256_loadu_si256(a), y = _mm256_loadu_si256(b);
    return (uint32_t)_mm256_movemask_epi8(_mm256_cmpeq_epi8(x, ge ? _mm256_max_epu8(x, y) : y));
}
static inline __attribute__((target(SF_WIDE)))
uint64_t sf_mask64(const void *a, const void *b, int ge) {
    __m512i x = _mm512_loadu_si512(a), y = _mm512_loadu_si512(b);
    return ge ? _mm512_cmpge_epu8_mask(x, y) : _mm512_cmpeq_epi8_mask(x, y);
}

/* Only complete blocks enter these functions. GCC can scalarize a loop
   over arrays of lanes while still emitting packed multiplies in an
   unreachable cleanup path. Keep the accumulator in a register here;
   reduce lanes in order, then let Nimony handle the partial block. */
static __attribute__((target(SF_MID), noinline, unused))
float sf_dot32(const float *x, const float *y, size_t blocks) {
    __m256 sum = _mm256_setzero_ps();
    for (size_t i = 0; i < blocks; ++i) {
        __m256 a = _mm256_loadu_ps(x + 8*i), b = _mm256_loadu_ps(y + 8*i);
        sum = _mm256_add_ps(sum, _mm256_mul_ps(a, b));
    }
    float lanes[8];
    _mm256_storeu_ps(lanes, sum);
    float result = lanes[0];
    for (int i = 1; i < 8; ++i) result += lanes[i];
    return result;
}
static __attribute__((target(SF_WIDE), noinline, unused))
float sf_dot64(const float *x, const float *y, size_t blocks) {
    __m512 sum = _mm512_setzero_ps();
    for (size_t i = 0; i < blocks; ++i) {
        __m512 a = _mm512_loadu_ps(x + 16*i), b = _mm512_loadu_ps(y + 16*i);
        sum = _mm512_add_ps(sum, _mm512_mul_ps(a, b));
    }
    float lanes[16];
    _mm512_storeu_ps(lanes, sum);
    float result = lanes[0];
    for (int i = 1; i < 16; ++i) result += lanes[i];
    return result;
}
#endif
