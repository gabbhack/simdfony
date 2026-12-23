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
static int sf_probe_width(void) {
    unsigned a, b, c, d;
    if (!__get_cpuid(1, &a, &b, &c, &d) || !(c & bit_OSXSAVE) || !(c & bit_AVX)) return 16;
    /* GCC and Clang can emit POPCNT in an AVX2-targeted function. It
       has a separate CPUID bit and may be masked by a hypervisor. */
    if (!(c & bit_POPCNT)) return 16;
    unsigned fma = c & bit_FMA;
    uint64_t regs = sf_xcr0();
    if ((regs & 6) != 6 || !__get_cpuid_count(7, 0, &a, &b, &c, &d) || !(b & bit_AVX2)) return 16;
    if ((regs & 0xe0) == 0xe0 && fma && (b & bit_AVX512F) && (b & bit_AVX512BW)) return 64;
    return 32;
}
static inline int sf_x86_width(void) {
    static int cached;
    int n = __atomic_load_n(&cached, __ATOMIC_RELAXED);
    if (!n) {
        n = sf_probe_width();
        __atomic_store_n(&cached, n, __ATOMIC_RELAXED);
    }
    return n;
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
