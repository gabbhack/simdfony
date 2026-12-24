#ifndef SIMDFONY_FILTER_H
#define SIMDFONY_FILTER_H
#include "targets.h"

/* Dispatch once for the span, never once per pack. Load all input before
   writing: written <= read implies written+64 <= read+64 <= n. Unlike
   compressStore on a general destination the discarded suffix here is dead.
   On Zen 4, compress to a register + ordinary store avoids a slow masked
   memory destination. The benchmark keeps a separate exact-store reference. */
static __attribute__((target(SF_WIDE ",avx512vbmi2"),noinline,unused))
size_t sf_remove64(uint8_t *p, size_t n, uint8_t key) {
    const __m512i needle = _mm512_set1_epi8((char)key);
    size_t read = 0, written = 0;
    for (; n - read >= 64; read += 64) {
        __m512i v = _mm512_loadu_si512(p + read);
        __mmask64 keep = _mm512_cmpneq_epi8_mask(v, needle);
        if (keep == 0) continue;
        if (keep != UINT64_MAX) v = _mm512_maskz_compress_epi8(keep, v);
        if (written != read || keep != UINT64_MAX) _mm512_storeu_si512(p + written, v);
        written += __builtin_popcountll(keep);
    }
    for (; read < n; ++read) {
        uint8_t v = p[read];
        p[written] = v;
        written += v != key;
    }
    return written;
}
#endif
