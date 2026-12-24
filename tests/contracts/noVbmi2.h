/* This test-only forced include intercepts the leaf calls, not the Nimony
   dispatch logic. No simulated feature may actually execute on the host. */
#include "../../src/simdfony/private/trusted/compact.h"
#include "../../src/simdfony/private/trusted/filter.h"
extern int sf_test_vbmi2, sf_test_queries, sf_test_calls;
#define sf_x86_features() (++sf_test_queries, SF_SSE2 | SF_SSSE3 | SF_POPCNT | SF_AVX2 | SF_FMA | \
                           SF_F16C | SF_AVX512F | SF_AVX512BW | \
                           (sf_test_vbmi2 ? SF_VBMI2 : 0))
#define sf_remove64(p, n, k) (++sf_test_calls, (size_t)17)
/* Write distinct markers that a portable copy of the input cannot produce. */
#define sf_compact32(out, in, n, bits) ((out)[0] = 32)
#define sf_compact_dq(out, in, size, bits) ((out)[0] = 64 + (size))
#define sf_compact16(out, in, n, bits) ((out)[0] = 16)
#define sf_compact_bw(out, in, size, bits) ((out)[0] = 255)
