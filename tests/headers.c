/* Exercise the actual C helpers independently of Nimony's little-endian
   arm64 ABI. Also use this TU to compile-check older intrinsic headers. */
#include "../src/simdfony/private/trusted/bytes.h"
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
    return 0;
}
