## Explicit whole-kernel selection. An argument is a ceiling, not evidence
## that the caller may use an instruction set. Always cap it at the host.
import simdfony/[vectors, kernels]

import simdfony/private/selection
export SimdLevel, supported, detectSimd

# Explicit levels always refer to fixed-width specializations, including
# when the unqualified five kernels can use an SVE/RVV implementation.
import simdfony/private/accelerate
template baseline(fixed, automatic: untyped): untyped {.untyped.} =
  # Native debug also uses the preferred static pack for dot and axpy.
  # Only native release has dedicated narrow kernels for all five entries.
  when defined(nimNativeBackend) and defined(release): automatic
  else: fixed

when multiX86:
  import std/assertions
  # Direct C helpers are available only in the opt-in dispatcher.
  include private/byteloops
  include private/numericloops
  func mask32(a, b: pointer; ge: cint): uint64 {.importc: "sf_mask32", header: "${path}/private/targets.h".}
  func mask64(a, b: pointer; ge: cint): uint64 {.importc: "sf_mask64", header: "${path}/private/targets.h".}

  func dot32(x, y: ptr float32; blocks: int): float32 {.importc: "sf_dot32", header: "${path}/private/targets.h".}
  func dot64(x, y: ptr float32; blocks: int): float32 {.importc: "sf_dot64", header: "${path}/private/targets.h".}

  template wideDot(V, x, y, product: untyped): float32 {.untyped.} =
    block:
      if x.len != y.len: failedAssertImpl("Simdfony: dot length mismatch")
      let width = lanes(V)
      let blocks = x.len div width
      var sum = 0'f32
      if blocks != 0: sum = product(addr x[0], addr y[0], blocks)
      for i in blocks * width ..< x.len: sum = sum + x[i] * y[i]
      sum

  # Reuse the portable loop. The comparison and the whole surrounding loop
  # have the same target, allowing the C optimizer to inline the helper.
  template comparison(a, b, format, cmp, ge: untyped): untyped {.untyped.} =
    let x = a
    let y = b
    fromBitMask(format, cmp(cast[pointer](addr x), cast[pointer](addr y), ge))
  template eq32(a, b: untyped): untyped {.untyped.} = comparison(a, b, U8x32, mask32, 0)
  template eq64(a, b: untyped): untyped {.untyped.} = comparison(a, b, U8x64, mask64, 0)
  template ge32(a, b: untyped): untyped {.untyped.} = comparison(a, b, U8x32, mask32, 1)
  template ge64(a, b: untyped): untyped {.untyped.} = comparison(a, b, U8x64, mask64, 1)

  template kernelsFor(isa, same, higher, Bytes, Floats, find, count, ascii, update: untyped) {.untyped.} =
    func find(x: openArray[byte]; k: byte): int {.noinline.}
    func count(x: openArray[byte]; k: byte): int {.noinline.}
    func ascii(x: openArray[byte]): bool {.noinline.}
    func update(y: var openArray[float32]; x: openArray[float32]; a: float32) {.noinline.}
    specialize(find, isa)
    specialize(count, isa)
    specialize(ascii, isa)
    specialize(update, isa)
    func find(x: openArray[byte]; k: byte): int {.noinline.} = findLoop(Bytes, x, k, same)
    func count(x: openArray[byte]; k: byte): int {.noinline.} = countLoop(Bytes, x, k, same)
    func ascii(x: openArray[byte]): bool {.noinline.} = asciiLoop(Bytes, x, higher)
    func update(y: var openArray[float32]; x: openArray[float32]; a: float32) {.noinline.} = axpyLoop(Floats, y, x, a)

  kernelsFor(midTarget, eq32, ge32, U8x32, F32x8, find32, count32, ascii32, axpy32)
  kernelsFor(wideTarget, eq64, ge64, U8x64, F32x16, find64, count64, ascii64, axpy64)

func findByte*(level: SimdLevel; x: openArray[byte]; k: byte): int =
  choose(level,
    findByte(Pack[1, byte], x, k),
    baseline(findByte(U8x16, x, k), findByte(x, k)),
    find32(x, k),
    find64(x, k)
  )

func countByte*(level: SimdLevel; x: openArray[byte]; k: byte): int =
  choose(level,
    countByte(Pack[1, byte], x, k),
    baseline(countByte(U8x16, x, k), countByte(x, k)),
    count32(x, k),
    count64(x, k)
  )

func isAscii*(level: SimdLevel; x: openArray[byte]): bool =
  choose(level,
    isAscii(Pack[1, byte], x),
    baseline(isAscii(U8x16, x), isAscii(x)),
    ascii32(x),
    ascii64(x)
  )

func dot*(level: SimdLevel; x, y: openArray[float32]): float32
    {.requires: x.len == y.len.} =
  choose(level,
    dot(Pack[1, float32], x, y),
    baseline(dot(F32x4, x, y), dot(x, y)),
    wideDot(F32x8, x, y, dot32),
    wideDot(F32x16, x, y, dot64)
  )

func axpy*(level: SimdLevel; y: var openArray[float32]; x: openArray[float32]; a: float32)
    {.requires: x.len == y.len.} =
  choose(level,
    axpy(Pack[1, float32], y, x, a),
    baseline(axpy(F32x4, y, x, a), axpy(y, x, a)),
    axpy32(y, x, a),
    axpy64(y, x, a)
  )
