## IEEE binary16 storage conversions and explicitly rounded arithmetic.
## `uint16` carries raw binary16 bit patterns so data stays usable with Pack
## load/store/shuffle; `+` on `Pack[N, uint16]` never means half-precision add.
## F16C conversions and FP16/ASIMDHP arithmetic are queried separately.
import simdfony/packs
import simdfony/private/validation
import simdfony/private/half_impl

func fromHalfBits*(bits: uint16): float32 {.inline.} =
  fromHalfBitsScalar(bits)

func toHalfBits*(x: float32): uint16 {.inline.} =
  toHalfBitsScalar(x)

func fromHalfBits*[N: static[int]](bits: Pack[N, uint16]): Pack[N, float32] {.inline.} =
  fromHalfBitsPack(bits)

func toHalfBits*[N: static[int]](x: Pack[N, float32]): Pack[N, uint16] {.inline.} =
  toHalfBitsPack(x)

func hasHalfConversions*(): bool {.inline.} =
  ## True when runtime hardware binary16 <-> binary32 conversions (F16C or NEON)
  ## are available on this build and CPU.
  hasHalfConversionsImpl()

func hasHalfArithmetic*(): bool {.inline.} =
  ## True when runtime hardware binary16 arithmetic (AVX-512 FP16+VL or
  ## AArch64 ASIMDHP) is available on this build and CPU.
  hasHalfArithmeticImpl()

func addHalf*(a, b: uint16): uint16 {.inline.} =
  toHalfBits(fromHalfBits(a) + fromHalfBits(b))
func subHalf*(a, b: uint16): uint16 {.inline.} =
  toHalfBits(fromHalfBits(a) - fromHalfBits(b))
func mulHalf*(a, b: uint16): uint16 {.inline.} =
  toHalfBits(fromHalfBits(a) * fromHalfBits(b))
func divHalf*(a, b: uint16): uint16 {.inline.} =
  toHalfBits(fromHalfBits(a) / fromHalfBits(b))

func addHalf*[N: static[int]](a, b: Pack[N, uint16]): Pack[N, uint16] {.inline.} =
  operateHalfPack(a, b, halfAdd)

func subHalf*[N: static[int]](a, b: Pack[N, uint16]): Pack[N, uint16] {.inline.} =
  operateHalfPack(a, b, halfSub)

func mulHalf*[N: static[int]](a, b: Pack[N, uint16]): Pack[N, uint16] {.inline.} =
  operateHalfPack(a, b, halfMul)

func divHalf*[N: static[int]](a, b: Pack[N, uint16]): Pack[N, uint16] {.inline.} =
  operateHalfPack(a, b, halfDiv)

func fromHalfBitsInto*(dst: var openArray[float32], src: openArray[uint16]) =
  requireDisjointTyped(dst, src)
  if system.len(src) == 0:
    return
  fromHalfBitsSlice(dst, src)

func toHalfBitsInto*(dst: var openArray[uint16], src: openArray[float32]) =
  requireDisjointTyped(dst, src)
  if system.len(src) == 0:
    return
  toHalfBitsSlice(dst, src)

func validateHalfTriple(dst, a, b: openArray[uint16]) {.inline.} =
  requireSameLen(system.len(dst), system.len(a))
  requireSameLen(system.len(dst), system.len(b))
  requireNoPartialOverlap(dst, a)
  requireNoPartialOverlap(dst, b)

func addHalfInto*(dst: var openArray[uint16], a, b: openArray[uint16]) =
  validateHalfTriple(dst, a, b)
  if dst.len == 0:
    return
  operateHalfSlice(dst, a, b, halfAdd)

func subHalfInto*(dst: var openArray[uint16], a, b: openArray[uint16]) =
  validateHalfTriple(dst, a, b)
  if dst.len == 0:
    return
  operateHalfSlice(dst, a, b, halfSub)

func mulHalfInto*(dst: var openArray[uint16], a, b: openArray[uint16]) =
  validateHalfTriple(dst, a, b)
  if dst.len == 0:
    return
  operateHalfSlice(dst, a, b, halfMul)

func divHalfInto*(dst: var openArray[uint16], a, b: openArray[uint16]) =
  validateHalfTriple(dst, a, b)
  if dst.len == 0:
    return
  operateHalfSlice(dst, a, b, halfDiv)
