/* Exercise the actual generated Nimony loop and dispatch, even on CI hosts
   without VBMI2. Replace the register ABI, target and permission probe as
   a unit. Only the standalone bytePredicates client may use this header. */
#ifndef SIMDFONY_PREDICATES_H
#define SIMDFONY_PREDICATES_H
#include "../../src/simdfony/private/trusted/targets.h"
#include <assert.h>
#include <string.h>
extern int sf_test_vbmi2, sf_test_queries, sf_test_calls;
static inline void sf_begin_predicate(void) { sf_test_calls = sf_test_queries = 0; }
static inline int sf_predicate_queries(void) { return sf_test_queries; }
static inline int sf_predicate_blocks(void) { return sf_test_calls; }
static inline int sf_predicate_enabled(void) { return sf_test_vbmi2; }
#define SF_FILTER_TARGET "sse2"
#define sf_x86_features() (++sf_test_queries, SF_AVX512BW | (sf_test_vbmi2 ? SF_VBMI2 : 0))
typedef struct { uint8_t bytes[64]; } sf_byte_register;
static inline sf_byte_register sf_read_bytes(const uint8_t *p) {
    sf_byte_register v;
    memcpy(v.bytes, p, 64);
    return v;
}
static inline void sf_write_bytes(uint8_t *p, sf_byte_register v) {
    memcpy(p, v.bytes, 64);
}
static inline uint64_t sf_keep_mask(sf_byte_register v, uint8_t key, int op) {
    ++sf_test_calls;
    uint64_t bits = 0;
    assert(op >= 0 && op < 8);
    for (unsigned i = 0; i < 64; ++i) {
        unsigned x = v.bytes[i];
        const unsigned keep[] = {x == key, x < key, x <= key, 0, x != key, x >= key, x > key, 1};
        bits |= (uint64_t)keep[op] << i;
    }
    return bits;
}
static inline sf_byte_register sf_pack_bytes(sf_byte_register v, uint64_t mask) {
    sf_byte_register out = {{0}};
    unsigned n = 0;
    for (unsigned i = 0; i < 64; ++i) if ((mask >> i) & 1) out.bytes[n++] = v.bytes[i];
    return out;
}
#endif
