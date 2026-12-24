/* Baseline GCC normally hides __ARM_FEATURE_SVE_BITS from the preprocessor.
   Check the header shared by the default kernels and generated loops. */
#include "../src/simdfony/private/trusted/loopops.h"
#ifdef __ARM_FEATURE_SVE
#error SVE leaked into the baseline target
#endif
__attribute__((target("+sve"))) size_t runtime_width(void) {
    return sf_vector_bytes();
}
