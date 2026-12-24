import simdfony/multiversion

# The public entry point and the variants live in a different module from
# their caller. Multiple expansions must have disjoint generated symbols.
simdKernel(float32, V):
  func affine*(values: var openArray[float32]; gain, offset: float32) =
    let scale = V.splat(gain)
    let bias = V.splat(offset)
    simdMap(V, values, sample):
      sample * scale + bias

simdKernel(byte, Bytes):
  func matches*(values: openArray[byte]; key: byte): int =
    let needle = Bytes.splat(key)
    result = 0
    for _, v, active in values.packs(Bytes):
      result = result + (v.eq(needle) and active).countTrue

simdKernel(uint16, V):
  func howWide*(): int = V.lanes

simdKernel(int64, V):
  proc observe*(seen: var int; supported, scalar, avx2: int) =
    inc seen
    seen += V.lanes + supported + scalar + avx2
