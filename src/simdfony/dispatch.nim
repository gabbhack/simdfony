## Explicit whole-kernel selection. An argument is a ceiling, not evidence
## that the caller may use an instruction set. Always cap it at the host.
import simdfony/[vectors, kernels]

type SimdLevel* = enum
  scalar, simd128, avx2, avx512

const multiX86 = defined(amd64) and not defined(nimNativeBackend) and not defined(simdfonyScalar)
when multiX86:
  func cpuWidth(): cint {.importc: "sf_x86_width", header: "${path}/private/targets.h".}

func detectSimd*(): SimdLevel =
  when multiX86:
    case cpuWidth()
    of 64: avx512
    of 32: avx2
    else: simd128
  elif (defined(arm64) or defined(amd64)) and not defined(simdfonyScalar): simd128
  else: scalar

func supported*(ceiling: SimdLevel): SimdLevel {.inline.} =
  let host = detectSimd()
  if ceiling < host: ceiling else: host

when multiX86:
  # Direct C helpers are available only in the opt-in dispatcher.
  include private/byteloops
  func mask32(a, b: pointer; ge: cint): uint64 {.importc: "sf_mask32", header: "${path}/private/targets.h".}
  func mask64(a, b: pointer; ge: cint): uint64 {.importc: "sf_mask64", header: "${path}/private/targets.h".}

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

  # A redeclaration after the forward declaration gives the C compiler the
  # target attribute without needing a literal spelling of Nimony's ABI name.
  template specialize(name, target: untyped) {.untyped.} =
    {.emit: ["extern __typeof__(", name, ") ", name, " __attribute__((target(", target, ")));"].}

  template kernelsFor(isa, same, higher, Bytes, Floats, find, count, ascii, product, update: untyped) {.untyped.} =
    func find(x: openArray[byte]; k: byte): int {.noinline.}
    func count(x: openArray[byte]; k: byte): int {.noinline.}
    func ascii(x: openArray[byte]): bool {.noinline.}
    func product(x, y: openArray[float32]): float32 {.noinline.}
    func update(y: var openArray[float32]; x: openArray[float32]; a: float32) {.noinline.}
    specialize(find, isa)
    specialize(count, isa)
    specialize(ascii, isa)
    specialize(product, isa)
    specialize(update, isa)
    func find(x: openArray[byte]; k: byte): int = findLoop(Bytes, x, k, same)
    func count(x: openArray[byte]; k: byte): int = countLoop(Bytes, x, k, same)
    func ascii(x: openArray[byte]): bool = asciiLoop(Bytes, x, higher)
    func product(x, y: openArray[float32]): float32 = dot(Floats, x, y)
    func update(y: var openArray[float32]; x: openArray[float32]; a: float32) = axpy(Floats, y, x, a)

  kernelsFor("SF_MID", eq32, ge32, U8x32, F32x8, find32, count32, ascii32, dot32, axpy32)
  kernelsFor("SF_WIDE", eq64, ge64, U8x64, F32x16, find64, count64, ascii64, dot64, axpy64)

template choose(level, one, base, mid, wide: untyped): untyped {.untyped.} =
  case supported(level)
  of scalar: one
  of simd128: base
  of avx2:
    when multiX86: mid
    else: base
  of avx512:
    when multiX86: wide
    else: base

func findByte*(level: SimdLevel; x: openArray[byte]; k: byte): int =
  choose(level, findByte(Pack[1, byte], x, k), findByte(U8x16, x, k), find32(x, k), find64(x, k))
func countByte*(level: SimdLevel; x: openArray[byte]; k: byte): int =
  choose(level, countByte(Pack[1, byte], x, k), countByte(U8x16, x, k), count32(x, k), count64(x, k))
func isAscii*(level: SimdLevel; x: openArray[byte]): bool =
  choose(level, isAscii(Pack[1, byte], x), isAscii(U8x16, x), ascii32(x), ascii64(x))
func dot*(level: SimdLevel; x, y: openArray[float32]): float32 {.requires: x.len == y.len.} =
  choose(level, dot(Pack[1, float32], x, y), dot(x, y), dot32(x, y), dot64(x, y))
func axpy*(level: SimdLevel; y: var openArray[float32]; x: openArray[float32]; a: float32) {.requires: x.len == y.len.} =
  choose(level, axpy(Pack[1, float32], y, x, a), axpy(y, x, a), axpy32(y, x, a), axpy64(y, x, a))
