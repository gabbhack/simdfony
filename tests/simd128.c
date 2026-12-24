/* Exercise the exact SIMD128 header used by a wasm-targeted C compiler,
   independently of the Nimony web runtime. */
#include "../src/simdfony/private/trusted/bytes.h"
static uint8_t bytes[129];
uint8_t *input(void) { return bytes; }
uint64_t compare(unsigned n, int ge) { return sf_compare(bytes+1, bytes+65, n, ge); }
