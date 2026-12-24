## Only build with the noVbmi2.h test doubles. Exercise the actual dispatch
## for four 512-bit shapes without requiring even AVX2 on the CI runner.
import simdfony, simdfony/private/trusted/capabilities, std/[assertions, syncio]
let cpu = usableFeatures()
assert avx512bw in cpu and avx512vbmi2 notin cpu
let bytes = U8x64.iota.compress(U8x64.fromBitMask(10))
let words = U16x32.iota.compress(U16x32.fromBitMask(10))
let dwords = U32x16.iota.compress(U32x16.fromBitMask(10))
let qwords = U64x8.iota.compress(U64x8.fromBitMask(10))
assert bytes[0] == 32, "expected AVX2 byte compaction"
assert words[0] == 1 and words[1] == 3 and words[2] == 0, "expected portable word compaction"
assert dwords[0] == 68 and qwords[0] == 72, "expected AVX-512 dword/qword compaction"
echo "AVX-512BW without VBMI2 dispatch ok"
