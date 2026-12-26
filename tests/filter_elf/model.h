/* Test-only forced-include model header for T4a filter dispatch verification (§10.1).
   Intercepts sf_probe_features() and sf_keep_* leaves WITHOUT changing production
   filter.nim / plan.nim / probe.nim dispatch code. Never used in production builds. */
#ifndef SIMDFONY_V2_FILTER_MODEL_H
#define SIMDFONY_V2_FILTER_MODEL_H

#include "../../src/simdfony/private/trusted/filter.h"

extern int sf_model_vbmi2;
extern int sf_model_queries;
extern int sf_model_hw_calls;
extern int sf_model_blocks;
extern int sf_model_last_op;

static inline void sf_model_reset(void) {
    sf_model_queries = 0;
    sf_model_hw_calls = 0;
    sf_model_blocks = 0;
    sf_model_last_op = -1;
}
static inline void sf_model_set_vbmi2(int v) { sf_model_vbmi2 = v; }
static inline int sf_model_get_vbmi2(void) { return sf_model_vbmi2; }
static inline int sf_model_get_queries(void) { return sf_model_queries; }
static inline int sf_model_get_hw_calls(void) { return sf_model_hw_calls; }
static inline int sf_model_get_blocks(void) { return sf_model_blocks; }
static inline int sf_model_get_last_op(void) { return sf_model_last_op; }

static inline uint32_t sf_model_probe(void) {
    ++sf_model_queries;
    uint32_t base = SF_FEAT_SSE2 | SF_FEAT_SSSE3 | SF_FEAT_POPCNT |
                    SF_FEAT_AVX2 | SF_FEAT_FMA | SF_FEAT_F16C |
                    SF_FEAT_AVX512F | SF_FEAT_AVX512BW;
    return sf_model_vbmi2 ? (base | SF_FEAT_AVX512VBMI2) : base;
}

static inline size_t sf_model_keep(uint8_t *p, size_t n, uint8_t key, int op) {
    ++sf_model_hw_calls;
    sf_model_blocks += (int)(n / 64);
    sf_model_last_op = op;
    size_t w = 0;
    for (size_t r = 0; r < n; ++r) {
        uint8_t v = p[r];
        int keep = 0;
        switch (op) {
            case 0: keep = (v == key); break;
            case 1: keep = (v != key); break;
            case 2: keep = (v <  key); break;
            case 3: keep = (v <= key); break;
            case 4: keep = (v >  key); break;
            default: keep = (v >= key); break;
        }
        if (keep) p[w++] = v;
    }
    return w;
}

#define sf_probe_features() sf_model_probe()
#define sf_keep_eq(p, n, k) sf_model_keep((p), (n), (k), 0)
#define sf_keep_ne(p, n, k) sf_model_keep((p), (n), (k), 1)
#define sf_keep_lt(p, n, k) sf_model_keep((p), (n), (k), 2)
#define sf_keep_le(p, n, k) sf_model_keep((p), (n), (k), 3)
#define sf_keep_gt(p, n, k) sf_model_keep((p), (n), (k), 4)
#define sf_keep_ge(p, n, k) sf_model_keep((p), (n), (k), 5)

#endif
