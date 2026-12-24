/* This test-only forced include intercepts the leaf calls, not the Nimony
   dispatch logic. No simulated feature may actually execute on the host. */
#include "../../src/simdfony/private/trusted/compact.h"
#define sf_x86_features() (SF_SSE2 | SF_SSSE3 | SF_POPCNT | SF_AVX2 | SF_FMA | \
                           SF_F16C | SF_AVX512F | SF_AVX512BW)
/* Write distinct markers that a portable copy of the input cannot produce. */
#define sf_compact32(out, in, n, bits) ((out)[0] = 32)
#define sf_compact_dq(out, in, size, bits) ((out)[0] = 64 + (size))
#define sf_compact16(out, in, n, bits) ((out)[0] = 16)
#define sf_compact_bw(out, in, size, bits) ((out)[0] = 255)
