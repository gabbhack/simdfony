import simdfony, std/[assertions, syncio]

func asBits(x: float32): uint32 =
  result = 0'u32
  copyMem(cast[pointer](addr result), cast[pointer](addr x), 4)

proc exhaustive() =
  for blockId in 0 ..< 4096:
    let input = iota(U16x16) + splat(U16x16, uint16(blockId * 16))
    let full = fromHalfBits(input)
    let back = toHalfBits(full)
    for j in 0 ..< 16:
      var h = input[j]
      assert asBits(full[j]) == asBits(fromHalfBits(h))
      if (h and 0x7fff'u16) > 0x7c00'u16: h = h or 0x200'u16
      assert back[j] == h
      assert toHalfBits(full[j]) == h

func asFloat(u: uint32): float32 =
  result = 0'f32
  copyMem(cast[pointer](addr result), cast[pointer](addr u), 4)

proc rounding() =
  # Every positive adjacent pair has a midpoint representable in binary32.
  # 65536 is the virtual upper neighbour at the overflow threshold.
  for i in 0 ..< 0x7c00:
    let h = uint16(i)
    let next = h + 1'u16
    let lo = fromHalfBits(h)
    let hi = if next == 0x7c00'u16: 65536'f32 else: fromHalfBits(next)
    assert hi > lo
    let middle = (lo + hi) * 0.5'f32
    let below = asFloat(asBits(middle) - 1'u32)
    let above = asFloat(asBits(middle) + 1'u32)
    let tie = if (i and 1) == 0: h else: next
    let input = [below, middle, above, lo, -below, -middle, -above, -lo]
    let expected = [h, tie, next, h, h or 0x8000'u16, tie or 0x8000'u16,
                    next or 0x8000'u16, h or 0x8000'u16]
    let v = toHalfBits(load(F32x8, input, 0))
    for j in 0 ..< 8:
      assert v[j] == expected[j]
      assert toHalfBits(input[j]) == expected[j]

proc special() =
  # Check the binary32 result before a round trip can quiet the NaN.
  assert asBits(fromHalfBits(0x7c01'u16)) == 0x7fc02000'u32
  # F16C processes 8 + 4 + 1 lanes. Each block needs distinct inputs.
  let mixed = iota(Pack[13, uint16]) + splat(Pack[13, uint16], 0x3c00'u16)
  let floats = fromHalfBits(mixed)
  let roundTrip = toHalfBits(floats)
  for i in 0 ..< 13:
    assert asBits(floats[i]) == asBits(fromHalfBits(mixed[i]))
    assert roundTrip[i] == mixed[i]
  assert asBits(fromHalfBits(0x8000'u16)) == 0x80000000'u32
  assert asBits(fromHalfBits(1'u16)) == 0x33800000'u32
  assert fromHalfBits(0x3c00'u16) == 1'f32
  assert fromHalfBits(0xfbff'u16) == -65504'f32
  assert asBits(fromHalfBits(0xfc00'u16)) == 0xff800000'u32
  let words = [0x7f800001'u32, 0xffbfffff'u32, 0x7f7fffff'u32, 1'u32, 0x80000001'u32]
  let input = reinterpret(Pack[5, float32], load(Pack[5, uint32], words, 0))
  let v = toHalfBits(input)
  assert v[0] == 0x7e00'u16 and v[1] == 0xffff'u16 and v[2] == 0x7c00'u16
  assert v[3] == 0'u16 and v[4] == 0x8000'u16
  let decoded = fromHalfBits(v)
  # Four F16C/NEON lanes and the scalar remainder must all be checked.
  for i in 0 ..< 5: assert asBits(decoded[i]) == asBits(fromHalfBits(v[i]))
  assert fromHalfBits(toHalfBits(splat(Pack[1, float32], 2'f32)))[0] == 2'f32

exhaustive()
rounding()
special()
echo "half ok"

func sameHalf(a, b: uint16): bool =
  # NaN payload and sign may differ; both answers must be quiet NaNs.
  a == b or ((a and 0x7e00'u16) == 0x7e00'u16 and (b and 0x7e00'u16) == 0x7e00'u16)

proc arithmetic() =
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
      assert sameHalf(plus[j], toHalfBits(l+r))
      assert sameHalf(minus[j], toHalfBits(l-r))
      assert sameHalf(product[j], toHalfBits(l*r))
      assert sameHalf(quotient[j], toHalfBits(l/r))
  let one = splat(Pack[1, uint16], 0x3c00'u16)
  assert addHalf(one, one)[0] == 0x4000'u16
  let max = splat(U16x32, 0x7bff'u16)
  assert mulHalf(max, max)[31] == 0x7c00'u16

proc multiBlock() =
  # Non-repeating inputs detect either operand reusing its first block.
  type Words = Pack[27, uint16]
  let a = iota(Words) * splat(Words, 83'u16) + splat(Words, 0x3c00'u16)
  let b = iota(Words) * splat(Words, 41'u16) + splat(Words, 0x3800'u16)
  let plus = addHalf(a, b)
  let minus = subHalf(a, b)
  let product = mulHalf(a, b)
  let quotient = divHalf(a, b)
  for i in 0 ..< 27:
    let x = fromHalfBits(a[i])
    let y = fromHalfBits(b[i])
    assert plus[i] == toHalfBits(x + y)
    assert minus[i] == toHalfBits(x - y)
    assert product[i] == toHalfBits(x * y)
    assert quotient[i] == toHalfBits(x / y)

arithmetic()
multiBlock()
echo "half arithmetic: ", hasHalfArithmetic()
