/* No feature instructions: synthetic register values, production decoder. */
#include "../../src/simdfony/private/trusted/targets.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    const unsigned c1 = bit_SSSE3 | bit_POPCNT | bit_OSXSAVE | bit_AVX | bit_FMA | (1u << 29);
    const unsigned b7 = bit_AVX2 | bit_AVX512F | bit_AVX512BW;
    const unsigned vbmi = 1u << 1, vbmi2 = 1u << 6;
    const unsigned base = SF_SSE2 | SF_SSSE3 | SF_POPCNT;
    const unsigned mid = base | SF_AVX2 | SF_FMA | SF_F16C;
    const unsigned wide = mid | SF_AVX512F | SF_AVX512BW;
    const uint64_t zmm = 0xe6; /* XMM, YMM, opmask and both ZMM state bits */

    assert(sf_decode_features(c1, b7, 0, zmm) == wide);
    assert(sf_decode_features(c1, b7, vbmi, zmm) == wide);
    assert(sf_decode_features(c1, b7, vbmi2, zmm) == (wide | SF_VBMI2));
    assert(sf_decode_features(c1, b7 & ~bit_AVX512BW, vbmi2, zmm) == (mid | SF_AVX512F));
    assert(sf_decode_features(c1, b7 & ~bit_AVX512F, vbmi2, zmm) == mid);
    assert(sf_decode_features(c1 & ~bit_FMA, b7, vbmi2, zmm) == (mid & ~SF_FMA));
    assert(sf_decode_features(c1 & ~bit_POPCNT, b7, vbmi2, zmm) == (mid & ~(SF_POPCNT | SF_AVX2)));
    assert(sf_decode_features(c1, 0, 0, zmm) == (mid & ~SF_AVX2));
    assert(sf_decode_features(c1 & ~bit_AVX, b7, vbmi2, zmm) == base);
    assert(sf_decode_features(c1 & ~bit_OSXSAVE, b7, vbmi2, zmm) == base);
    for (unsigned bit = 2; bit <= 0x80; bit <<= 1) {
        if (zmm & bit) assert(sf_decode_features(c1, b7, vbmi2, zmm & ~bit) == (bit <= 4 ? base : mid));
    }
    puts("CPUID and XCR0 feature decoding ok");
    return 0;
}
