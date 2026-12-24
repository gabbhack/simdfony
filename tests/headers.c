/* Exercise the actual C helpers independently of Nimony's little-endian
   arm64 ABI. Also use this TU to compile-check older intrinsic headers. */
#include "../src/simdfony/private/trusted/bytes.h"
#include "../src/simdfony/private/trusted/compact.h"
#if defined(__x86_64__)
#include "../src/simdfony/private/trusted/filter.h"
#include "../src/simdfony/private/trusted/predicates.h"
__attribute__((target(SF_FILTER_TARGET))) void predicate(uint8_t *p, uint8_t key) {
    __m512i v = _mm512_loadu_si512(p);
    _mm512_storeu_si512(p, sf_pack_bytes(v, sf_keep_mask(v, key, 5)));
}
#endif
#include "../src/simdfony/private/trusted/half.h"
#include "../src/simdfony/private/trusted/halfops.h"

static __attribute__((noinline)) uint64_t mask(const uint8_t *a, const uint8_t *b, int ge) {
    return sf_compare(a, b, 16, ge);
}

/* Keep these externally visible so compile-only checks lower intrinsics. */
size_t arithmetic(const uint16_t *a, const uint16_t *b, uint16_t *dst, int op) {
    return sf_has_half_ops() ? sf_half_ops(a, b, dst, 8, op) : 0;
}
size_t roundtrip(const uint16_t *src, float *work, uint16_t *dst) {
    size_t n = sf_half_load(src, work, 8);
    return sf_half_store(work, dst, n);
}

int main(void) {
    uint8_t a[16] = {0}, b[16] = {0};
    for (unsigned i = 0; i < 16; ++i) {
        a[i] = 128;
        if (mask(a, b, 0) != (0xffffu ^ (1u << i))) return 1;
        if (mask(b, a, 1) != (0xffffu ^ (1u << i))) return 2;
        a[i] = 0;
    }
#if defined(__aarch64__)
    /* The helper appends to a zero-initialized buffer. Check address order,
       including the transition between the two 8-byte control words. */
    for (unsigned i = 0; i < 16; ++i) a[i] = (uint8_t)(i + 1);
    for (unsigned bits = 0; bits <= 0xffff; ++bits) {
        uint8_t packed[16] = {0};
        sf_compact16(packed, a, 16, bits);
        unsigned j = 0;
        for (unsigned i = 0; i < 16; ++i) {
            if (((bits >> i) & 1u) && packed[j++] != a[i]) return 3;
        }
        while (j < 16) if (packed[j++] != 0) return 4;
    }
#endif
    return 0;
}
