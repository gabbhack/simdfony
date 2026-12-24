/* Standalone comparison for the byte filter, not an implementation of the
   library API. The benchmark checks the host once before calling this. */
#include "../src/simdfony/private/trusted/filter.h"
int sf_can_reference(void) { return (sf_x86_features() & SF_VBMI2) != 0; }
__attribute__((target(SF_WIDE ",avx512vbmi2"),noinline))
size_t sf_reference(unsigned char *p, size_t n) {
    size_t read = 0, written = 0;
    for (; n - read >= 64; read += 64) {
        __m512i v = _mm512_loadu_si512(p + read);
        __mmask64 m = _mm512_cmpneq_epi8_mask(v, _mm512_setzero_si512());
        _mm512_mask_compressstoreu_epi8(p + written, m, v);
        written += __builtin_popcountll(m);
    }
    for (; read < n; ++read) if (p[read]) p[written++] = p[read];
    return written;
}

/* Same register kernel without a per-call capability query. Both direct
   entries are called only after sf_can_reference succeeds. */
size_t sf_direct_register(unsigned char *p, size_t n) {
    return sf_remove64(p, n, 0);
}
