## IEEE binary16 storage and explicitly rounded arithmetic. Passing raw uint16 bits
## keeps the data usable with load, store, shuffle and the existing pack ABI.
import simdfony/vectors
from simdfony/private/lanes import laneIndices
import simdfony/private/trusted/[bits, halfblocks]

func decode16(u: uint16): uint32 =
  let bits = uint32(u)
  let sign = (bits and 0x8000'u32) shl 16
  let exp = (bits shr 10) and 31'u32
  var frac = bits and 1023'u32
  if exp == 31'u32:
    if frac == 0: return sign or 0x7f800000'u32
    return sign or 0x7fc00000'u32 or (frac shl 13)
  if exp != 0:
    return sign or ((exp + 112'u32) shl 23) or (frac shl 13)
  if frac == 0: return sign
  var e = 113'u32
  while frac < 1024'u32:
    frac = frac shl 1
    dec e
  sign or (e shl 23) or ((frac and 1023'u32) shl 13)

func encode16(u: uint32): uint16 =
  let sign = uint16((u shr 16) and 0x8000'u32)
  let exp = (u shr 23) and 255'u32
  let frac = u and 0x7fffff'u32
  if exp == 255 and frac != 0:
    return sign or 0x7e00'u16 or uint16(frac shr 13)
  if exp > 142: return sign or 0x7c00'u16
  if exp < 102: return sign
  # Subnormal destinations have no implicit bit. Include it before shifting,
  # then apply the same round-to-nearest/even rule to both ranges. Adding
  # the carry to the entire magnitude also handles exponent transitions.
  var shift = 13
  var significand = frac
  var magnitude = 0'u32
  if exp < 113:
    shift += 113 - int(exp)
    significand = frac or 0x800000'u32
  else:
    magnitude = (exp - 112'u32) shl 10
  let midpoint = 1'u32 shl (shift-1)
  let tail = significand and ((1'u32 shl shift) - 1'u32)
  magnitude = magnitude or (significand shr shift)
  if tail > midpoint or (tail == midpoint and (magnitude and 1'u32) != 0):
    inc magnitude
  sign or uint16(magnitude)

func fromHalfBits*(bits: uint16): float32 =
  floatFromBits(decode16(bits))

func toHalfBits*(x: float32): uint16 =
  encode16(floatBits(x))

func fromHalfBits*[N: static[int]](bits: Pack[N, uint16]): Pack[N, float32] {.inline.} =
  var tmp = default(array[N, float32])
  var start = 0
  when halfBlocks and N >= 4:
    var src = default(array[N, uint16])
    store(src, 0, bits)
    start = unpackPrefix(src, tmp)
  for i in laneIndices(start, N): tmp[i] = fromHalfBits(bits[i])
  load(Pack[N, float32], tmp, 0)

func toHalfBits*[N: static[int]](x: Pack[N, float32]): Pack[N, uint16] {.inline.} =
  var tmp = default(array[N, uint16])
  var start = 0
  when halfBlocks and N >= 4:
    var src = default(array[N, float32])
    store(src, 0, x)
    start = packPrefix(src, tmp)
  for i in laneIndices(start, N): tmp[i] = toHalfBits(x[i])
  load(Pack[N, uint16], tmp, 0)

# Keep half arithmetic separate from unsigned arithmetic on the storage type.
func hasHalfArithmetic*(): bool = hardwareAvailable()

template halfOp(name, op, id: untyped) {.untyped.} =
  func name*[N: static[int]](a, b: Pack[N, uint16]): Pack[N, uint16] {.inline.} =
    var dst = default(array[N, uint16])
    var i = 0
    when canCheckHalf and N >= 8:
      var left = default(array[N, uint16])
      var right = default(array[N, uint16])
      store(left, 0, a)
      store(right, 0, b)
      i = operatePrefix(left, right, dst, id)
    while i < N:
      dst[i] = toHalfBits(op(fromHalfBits(a[i]), fromHalfBits(b[i])))
      inc i
    load(Pack[N, uint16], dst, 0)

halfOp(addHalf, `+`, halfAdd)
halfOp(subHalf, `-`, halfSub)
halfOp(mulHalf, `*`, halfMul)
halfOp(divHalf, `/`, halfDiv)
