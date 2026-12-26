#ifndef SIMDFONY_V2_LOOPTARGETS_H
#define SIMDFONY_V2_LOOPTARGETS_H

/* Target attribute macros for x86-64 multi-target fixed-width loop bodies.
   Clang 19-21 can disable EVEX-512 separately (e.g. Zig -mcpu=baseline). */
#if defined(__clang__) && __clang_major__ >= 19 && __clang_major__ <= 21
#define SF_LOOP_WIDE "avx2,avx512f,avx512bw,evex512"
#else
#define SF_LOOP_WIDE "avx2,avx512f,avx512bw"
#endif
#define SF_LOOP_MID "avx2"

#endif
