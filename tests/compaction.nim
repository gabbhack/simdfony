import simdfony, std/[assertions, syncio]
when defined(amd64) and not defined(nimNativeBackend) and not defined(simdfonyScalar):
  import simdfony/private/trusted/capabilities
  let cpu = usableFeatures()
  assert sse2 in cpu
  if avx512vbmi2 in cpu: assert avx512bw in cpu and avx512f in cpu
  if avx512bw in cpu: assert avx2Support in cpu and fma in cpu
  if avx2Support in cpu: assert popcnt in cpu
  if avx512vbmi2 in cpu: echo "bytes: vbmi2"
  elif avx2Support in cpu: echo "bytes: avx2"
  elif ssse3 in cpu: echo "bytes: ssse3"
  else: echo "bytes: portable"

proc check[N: static[int]; T: SomeUnsignedInt](V: typedesc[Pack[N, T]]; bits: uint64) =
  let input = V.iota + V.splat(T(1))
  let packed = input.compress(V.fromBitMask(bits))
  var j = 0
  for i in 0 ..< N:
    if (bits and (1'u64 shl i)) != 0:
      assert int(packed[j]) == i + 1
      inc j
  while j < N:
    assert int(packed[j]) == 0
    inc j

for i in 0 .. 65535:
  check(U8x16, uint64(i))
  # Three groups also exercise SSSE3 on AVX2 and VBMI2 hosts. Place the
  # variable group between partially selected neighbours to check offsets.
  when defined(amd64) and not defined(nimNativeBackend) and not defined(simdfonyScalar):
    check(Pack[48, byte], 0x8421_0000_5a5a'u64 or (uint64(i) shl 16))
var bits = high(uint64)
for i in 0 .. 1024:
  check(U8x32, bits)
  check(Pack[48, byte], bits)
  check(U8x64, bits)
  check(U16x32, bits)
  check(U32x16, bits)
  check(U64x8, bits)
  bits = bits * 6364136223846793005'u64 + 1442695040888963407'u64
for m in [0'u64, 1'u64, 1'u64 shl 63, high(uint64)]: check(U8x64, m)
let input = U32x16.splat(0x7fc00000'u32) + U32x16.iota
let resultBits = U32x16.reinterpret(F32x16.reinterpret(input).compress(U32x16.fromBitMask(10)))
assert resultBits[0] == input[1] and resultBits[1] == input[3] and resultBits[2] == 0
echo "compaction ok"
