#ifndef SIMDFONY_PREDICATES_H
#define SIMDFONY_PREDICATES_H
#include "targets.h"
#define SF_FILTER_TARGET SF_WIDE ",avx512vbmi2"
typedef __m512i sf_byte_register;
#define sf_read_bytes(p) _mm512_loadu_si512(p)
#define sf_write_bytes(p, v) _mm512_storeu_si512((p), (v))
/* Arguments used once. Keep the comparison immediate visible at -O0 too.
   No register crosses a generated function boundary. */
#define sf_keep_mask(v, key, cmp) _mm512_cmp_epu8_mask((v), _mm512_set1_epi8((char)(key)), (cmp))
#define sf_pack_bytes(v, mask) _mm512_maskz_compress_epi8((mask), (v))
#endif
