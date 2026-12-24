## Explicit whole-kernel selection. An argument is a ceiling, not evidence
## that the caller may use an instruction set. Always cap it at the host.
import simdfony/[vectors, kernels]
import simdfony/private/width

import simdfony/private/trusted/selection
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
  include private/trusted/x86calls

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
    dotMid(x, y),
    dotWide(x, y)
  )

func axpy*(level: SimdLevel; y: var openArray[float32]; x: openArray[float32]; a: float32)
    {.requires: x.len == y.len.} =
  choose(level,
    axpy(Pack[1, float32], y, x, a),
    baseline(axpy(F32x4, y, x, a), axpy(y, x, a)),
    axpy32(y, x, a),
    axpy64(y, x, a)
  )
