import simdfony/multiversion

# The public entry point and the variants live in a different module from
# their caller. Multiple expansions must have disjoint generated symbols.
simdKernel(float32, V):
  func affine*(values: var openArray[float32]; gain, offset: float32) =
    let scale = splat(V, gain)
    let bias = splat(V, offset)
    simdMap(V, values, sample):
      sample * scale + bias

simdKernel(byte, Bytes):
  func matches*(values: openArray[byte]; key: byte): int =
    var i = 0
    result = 0
    let needle = splat(Bytes, key)
    while i < values.len:
      let part = loadPart(Bytes, values, i)
      result += countTrue(eq(part.value, needle) and firstN(Bytes, part.count))
      i += part.count

simdKernel(uint16, V):
  func howWide*(): int = lanes(V)

simdKernel(int64, V):
  proc observe*(seen: var int; supported, scalar, avx2: int) =
    inc seen
    seen += lanes(V) + supported + scalar + avx2
