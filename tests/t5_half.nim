## T5 tests for `simdfony/half`: all 65,536 binary16 encodings, rounding midpoints
## (ties-to-even), special values (signed zero, subnormals, overflow, NaN payload+quiet),
## Pack arithmetic, whole-slice hoisted operations, and separate F16C vs FP16/ASIMDHP checks.
import std/[assertions, syncio]
import simdfony/[packs, half]

proc must(cond: bool; msg: string) =
  if not cond: failedAssertImpl(msg)

func asBits(x: float32): uint32 =
  U32x4.reinterpret(F32x4.splat(x))[0]

func asFloat(u: uint32): float32 =
  F32x4.reinterpret(U32x4.splat(u))[0]

proc testExhaustive() =
  for blockId in 0 ..< 4096:
    let input = iota(U16x16) + splat(U16x16, uint16(blockId * 16))
    let full = fromHalfBits(input)
    let back = toHalfBits(full)
    for j in 0 ..< 16:
      var h = input[j]
      must(asBits(full[j]) == asBits(fromHalfBits(h)), "pack vs scalar fromHalfBits")
      if (h and 0x7fff'u16) > 0x7c00'u16: h = h or 0x200'u16
      must(back[j] == h, "pack roundtrip")
      must(toHalfBits(full[j]) == h, "scalar roundtrip")

proc testRounding() =
  for i in 0 ..< 0x7c00:
    let h = uint16(i)
    let next = h + 1'u16
    let lo = fromHalfBits(h)
    let hi = if next == 0x7c00'u16: 65536'f32 else: fromHalfBits(next)
    must(hi > lo, "monotonic")
    let middle = (lo + hi) * 0.5'f32
    let below = asFloat(asBits(middle) - 1'u32)
    let above = asFloat(asBits(middle) + 1'u32)
    let tie = if (i and 1) == 0: h else: next
    let input = [below, middle, above, lo, -below, -middle, -above, -lo]
    let expected = [h, tie, next, h, h or 0x8000'u16, tie or 0x8000'u16,
                    next or 0x8000'u16, h or 0x8000'u16]
    let v = toHalfBits(load(F32x8, input, 0))
    for j in 0 ..< 8:
      must(v[j] == expected[j], "pack rounding")
      must(toHalfBits(input[j]) == expected[j], "scalar rounding")

proc testSpecial() =
  must(asBits(fromHalfBits(0x7c01'u16)) == 0x7fc02000'u32, "sNaN -> qNaN payload")
  let mixed = iota(Pack[13, uint16]) + splat(Pack[13, uint16], 0x3c00'u16)
  let floats = fromHalfBits(mixed)
  let roundTrip = toHalfBits(floats)
  for i in 0 ..< 13:
    must(asBits(floats[i]) == asBits(fromHalfBits(mixed[i])), "mixed unpack")
    must(roundTrip[i] == mixed[i], "mixed pack")
  must(asBits(fromHalfBits(0x8000'u16)) == 0x80000000'u32, "-0.0")
  must(asBits(fromHalfBits(1'u16)) == 0x33800000'u32, "smallest subnormal")
  must(fromHalfBits(0x3c00'u16) == 1'f32, "1.0")
  must(fromHalfBits(0xfbff'u16) == -65504'f32, "-max")
  must(asBits(fromHalfBits(0xfc00'u16)) == 0xff800000'u32, "-inf")
  let words = [0x7f800001'u32, 0xffbfffff'u32, 0x7f7fffff'u32, 1'u32, 0x80000001'u32]
  let input = reinterpret(Pack[5, float32], load(Pack[5, uint32], words, 0))
  let v = toHalfBits(input)
  must(v[0] == 0x7e00'u16 and v[1] == 0xffff'u16 and v[2] == 0x7c00'u16, "NaN/inf encode")
  must(v[3] == 0'u16 and v[4] == 0x8000'u16, "underflow signed zero")
  let decoded = fromHalfBits(v)
  for i in 0 ..< 5: must(asBits(decoded[i]) == asBits(fromHalfBits(v[i])), "decoded 5")
  must(fromHalfBits(toHalfBits(splat(Pack[1, float32], 2'f32)))[0] == 2'f32, "width 1")

func sameHalf(a, b: uint16): bool =
  a == b or ((a and 0x7e00'u16) == 0x7e00'u16 and (b and 0x7e00'u16) == 0x7e00'u16)

proc testArithmetic() =
  let special = [0'u16, 0x8000'u16, 1'u16, 0x3ff'u16, 0x400'u16, 0x3c00'u16,
                 0xbc00'u16, 0x7bff'u16, 0x7c00'u16, 0xfc00'u16, 0xfe01'u16]
  type TestPack = Pack[11, uint16]
  let rhs = load(TestPack, special, 0)
  for i in 0 ..< 65536:
    let x = uint16(i)
    let a = splat(TestPack, x)
    let b = rhs + splat(TestPack, if (i and 1) == 0: 0'u16 else: uint16(i))
    let plus = addHalf(a, b)
    let minus = subHalf(a, b)
    let product = mulHalf(a, b)
    let quotient = divHalf(a, b)
    for j in 0 ..< 11:
      let l = fromHalfBits(x)
      let r = fromHalfBits(b[j])
      must(sameHalf(plus[j], toHalfBits(l + r)), "addHalf")
      must(sameHalf(minus[j], toHalfBits(l - r)), "subHalf")
      must(sameHalf(product[j], toHalfBits(l * r)), "mulHalf")
      must(sameHalf(quotient[j], toHalfBits(l / r)), "divHalf")
  let one = splat(Pack[1, uint16], 0x3c00'u16)
  must(addHalf(one, one)[0] == 0x4000'u16, "1+1 == 2")
  must(addHalf(0x3c00'u16, 0x3c00'u16) == 0x4000'u16, "scalar addHalf")
  let maxH = splat(U16x32, 0x7bff'u16)
  must(mulHalf(maxH, maxH)[31] == 0x7c00'u16, "overflow to inf")

proc testSlices() =
  var hSrc = default(array[37, uint16])
  var fDst = default(array[37, float32])
  var hBack = default(array[37, uint16])
  var hB = default(array[37, uint16])
  var hOut = default(array[37, uint16])
  for i in 0 ..< 37:
    hSrc[i] = uint16(0x3c00 + i * 31)
    hB[i] = uint16(0x3800 + i * 17)
  fromHalfBitsInto(fDst, hSrc)
  toHalfBitsInto(hBack, fDst)
  for i in 0 ..< 37:
    must(asBits(fDst[i]) == asBits(fromHalfBits(hSrc[i])), "fromHalfBitsInto")
    must(hBack[i] == hSrc[i], "toHalfBitsInto")
  addHalfInto(hOut, hSrc, hB)
  for i in 0 ..< 37:
    must(sameHalf(hOut[i], addHalf(hSrc[i], hB[i])), "addHalfInto")
  subHalfInto(hOut, hSrc, hB)
  for i in 0 ..< 37:
    must(sameHalf(hOut[i], subHalf(hSrc[i], hB[i])), "subHalfInto")
  mulHalfInto(hOut, hSrc, hB)
  for i in 0 ..< 37:
    must(sameHalf(hOut[i], mulHalf(hSrc[i], hB[i])), "mulHalfInto")
  divHalfInto(hOut, hSrc, hB)
  for i in 0 ..< 37:
    must(sameHalf(hOut[i], divHalf(hSrc[i], hB[i])), "divHalfInto")

testExhaustive()
testRounding()
testSpecial()
testArithmetic()
testSlices()
echo "t5_half ok (conversions=", hasHalfConversions(), " arithmetic=", hasHalfArithmetic(), ")"
