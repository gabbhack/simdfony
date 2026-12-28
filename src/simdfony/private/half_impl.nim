## IEEE binary16 reference encoding/decoding and pack/slice implementations.
import simdfony/packs
from simdfony/private/lanes import laneIndices
import simdfony/private/trusted/[bits, halfblocks]

export HalfOp

func decode16(u: uint16): uint32 =
  let raw = uint32(u)
  let sign = (raw and 0x8000'u32) shl 16
  let exp = (raw shr 10) and 31'u32
  var frac = raw and 1023'u32
  if exp == 31'u32:
    if frac == 0'u32:
      return sign or 0x7f800000'u32
    return sign or 0x7fc00000'u32 or (frac shl 13)
  if exp != 0'u32:
    return sign or ((exp + 112'u32) shl 23) or (frac shl 13)
  if frac == 0'u32:
    return sign
  var e = 113'u32
  while frac < 1024'u32:
    frac = frac shl 1
    dec e
  sign or (e shl 23) or ((frac and 1023'u32) shl 13)

func encode16(u: uint32): uint16 =
  let sign = uint16((u shr 16) and 0x8000'u32)
  let exp = (u shr 23) and 255'u32
  let frac = u and 0x7fffff'u32
  if exp == 255'u32 and frac != 0'u32:
    return sign or 0x7e00'u16 or uint16(frac shr 13)
  if exp > 142'u32:
    return sign or 0x7c00'u16
  if exp < 102'u32:
    return sign
  # Subnormal destinations have no implicit bit. Include it before shifting,
  # then apply the same round-to-nearest/even rule to both ranges. Adding
  # the carry to the entire magnitude also handles exponent transitions.
  var shift = 13
  var significand = frac
  var magnitude = 0'u32
  if exp < 113'u32:
    shift += 113 - int(exp)
    significand = frac or 0x800000'u32
  else:
    magnitude = (exp - 112'u32) shl 10
  let midpoint = 1'u32 shl (shift - 1)
  let tail = significand and ((1'u32 shl shift) - 1'u32)
  magnitude = magnitude or (significand shr shift)
  if tail > midpoint or (tail == midpoint and (magnitude and 1'u32) != 0'u32):
    inc magnitude
  sign or uint16(magnitude)

func fromHalfBitsScalar*(raw: uint16): float32 {.inline.} =
  floatFromBits(decode16(raw))

func toHalfBitsScalar*(x: float32): uint16 {.inline.} =
  encode16(floatBits(x))

func fromHalfBitsPack*[N: static[int]](
    raw: Pack[N, uint16]
): Pack[N, float32] {.inline.} =
  var tmp = default(array[N, float32])
  var start = 0
  when halfHardware and N >= 4:
    var src = default(array[N, uint16])
    store(src, 0, raw)
    start = unpackStaticPrefix(src, tmp)
  for i in laneIndices(start, N):
    tmp[i] = fromHalfBitsScalar(raw[i])
  load(Pack[N, float32], tmp, 0)

func toHalfBitsPack*[N: static[int]](x: Pack[N, float32]): Pack[N, uint16] {.inline.} =
  var tmp = default(array[N, uint16])
  var start = 0
  when halfHardware and N >= 4:
    var src = default(array[N, float32])
    store(src, 0, x)
    start = packStaticPrefix(src, tmp)
  for i in laneIndices(start, N):
    tmp[i] = toHalfBitsScalar(x[i])
  load(Pack[N, uint16], tmp, 0)

func applyHalfScalar(a, b: uint16, op: HalfOp): uint16 {.inline.} =
  let x = fromHalfBitsScalar(a)
  let y = fromHalfBitsScalar(b)
  case op
  of halfAdd:
    toHalfBitsScalar(x + y)
  of halfSub:
    toHalfBitsScalar(x - y)
  of halfMul:
    toHalfBitsScalar(x * y)
  of halfDiv:
    toHalfBitsScalar(x / y)

func operateHalfPack*[N: static[int]](
    a, b: Pack[N, uint16], op: HalfOp
): Pack[N, uint16] {.inline.} =
  var dst = default(array[N, uint16])
  var start = 0
  when halfHardware and N >= 8:
    var left = default(array[N, uint16])
    var right = default(array[N, uint16])
    store(left, 0, a)
    store(right, 0, b)
    start = operateStaticPrefix(left, right, dst, op)
  for i in laneIndices(start, N):
    dst[i] = applyHalfScalar(a[i], b[i], op)
  load(Pack[N, uint16], dst, 0)

func hasHalfConversionsImpl*(): bool {.inline.} =
  conversionsAvailable()
func hasHalfArithmeticImpl*(): bool {.inline.} =
  arithmeticAvailable()

func fromHalfBitsSlice*(dst: var openArray[float32], src: openArray[uint16]) =
  let start = unpackSlicePrefix(dst, src)
  for i in laneIndices(start, src.len):
    dst[i] = fromHalfBitsScalar(src[i])

func toHalfBitsSlice*(dst: var openArray[uint16], src: openArray[float32]) =
  let start = packSlicePrefix(dst, src)
  for i in laneIndices(start, src.len):
    dst[i] = toHalfBitsScalar(src[i])

func operateHalfSlice*(
    dst: var openArray[uint16], a, b: openArray[uint16], op: HalfOp
) =
  let start = operateSlicePrefix(dst, a, b, op)
  for i in laneIndices(start, a.len):
    dst[i] = applyHalfScalar(a[i], b[i], op)
