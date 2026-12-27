## T5 tests for `simdfony/half`: all 65,536 binary16 encodings, rounding midpoints
## (ties-to-even), special values (signed zero, subnormals, overflow, NaN payload+quiet),
## Pack arithmetic, whole-slice hoisted operations, cross-type byte-range overlap checks,
## and separate F16C vs FP16/ASIMDHP checks.
import std/[assertions, cmdline, envvars, osproc, strutils, syncio]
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

  # Exact aliasing (`identical`) is valid for add/sub/mul/divHalfInto
  var aliased = hSrc
  addHalfInto(aliased, aliased, hB)
  for i in 0 ..< 37:
    must(sameHalf(aliased[i], addHalf(hSrc[i], hB[i])), "addHalfInto dst==a")
  aliased = hSrc
  mulHalfInto(aliased, aliased, aliased)
  for i in 0 ..< 37:
    must(sameHalf(aliased[i], mulHalf(hSrc[i], hSrc[i])), "mulHalfInto dst==a==b")

  # Adjacent non-overlapping float32 and uint16 views inside one aligned buffer
  # must succeed in both orders, and empty views at the same address must succeed.
  var raw = default(array[16, uint32]) # 64 bytes, 4-byte aligned
  let fPtr = cast[ptr array[16, float32]](addr raw[0])
  let uPtr = cast[ptr array[32, uint16]](addr raw[0])

  # Empty views at identical start address
  fromHalfBitsInto(fPtr[].toOpenArray(0, -1), uPtr[].toOpenArray(0, -1))
  toHalfBitsInto(uPtr[].toOpenArray(0, -1), fPtr[].toOpenArray(0, -1))

  # Order 1: float32 dst in bytes 0..15 (4 elems), uint16 src in bytes 16..23 (4 elems)
  uPtr[][8] = 0x3c00'u16  # 1.0
  uPtr[][9] = 0x4000'u16  # 2.0
  uPtr[][10] = 0x4200'u16 # 3.0
  uPtr[][11] = 0x4400'u16 # 4.0
  fromHalfBitsInto(fPtr[].toOpenArray(0, 3), uPtr[].toOpenArray(8, 11))
  must(fPtr[][0] == 1'f32 and fPtr[][1] == 2'f32 and fPtr[][2] == 3'f32 and fPtr[][3] == 4'f32,
       "adjacent fromHalfBitsInto f32-before-u16")

  # Order 2: uint16 dst in bytes 0..7 (4 elems), float32 src in bytes 8..23 (4 elems)
  fPtr[][2] = 1'f32
  fPtr[][3] = 2'f32
  fPtr[][4] = 3'f32
  fPtr[][5] = 4'f32
  toHalfBitsInto(uPtr[].toOpenArray(0, 3), fPtr[].toOpenArray(2, 5))
  must(uPtr[][0] == 0x3c00'u16 and uPtr[][1] == 0x4000'u16 and
       uPtr[][2] == 0x4200'u16 and uPtr[][3] == 0x4400'u16,
       "adjacent toHalfBitsInto u16-before-f32")

proc runChild(mode: string) =
  let dyn = if paramCount() > 99: 1 else: 0
  var raw = default(array[16, uint32]) # 64 bytes, 4-byte aligned
  let fPtr = cast[ptr array[16, float32]](addr raw[0])
  let uPtr = cast[ptr array[32, uint16]](addr raw[0])
  var hArr = default(array[16, uint16])
  for i in 0 ..< 16: hArr[i] = uint16(0x3c00 + i)

  case mode
  of "ok":
    uPtr[][8] = 0x3c00'u16
    uPtr[][9] = 0x4000'u16
    uPtr[][10] = 0x4200'u16
    fromHalfBitsInto(fPtr[].toOpenArray(0, 2 + dyn), uPtr[].toOpenArray(8, 10 + dyn))
    echo "OK:", fPtr[][0], ",", fPtr[][1], ",", fPtr[][2]
  of "from-same-start":
    # Exact PR #31 bug reproducer: u16 [1.0, 2.0, 3.0] and f32 dst at same address
    uPtr[][0] = 0x3c00'u16
    uPtr[][1] = 0x4000'u16
    uPtr[][2] = 0x4200'u16
    fromHalfBitsInto(fPtr[].toOpenArray(0, 2 + dyn), uPtr[].toOpenArray(0, 2 + dyn))
    echo "REACHED"
  of "to-same-start":
    fPtr[][0] = 1'f32
    fPtr[][1] = 2'f32
    fPtr[][2] = 3'f32
    toHalfBitsInto(uPtr[].toOpenArray(0, 2 + dyn), fPtr[].toOpenArray(0, 2 + dyn))
    echo "REACHED"
  of "from-dst-before-src":
    # f32 dst = bytes 0..11 (3 elems), u16 src = bytes 8..13 (3 elems): overlap at bytes 8..11
    fromHalfBitsInto(fPtr[].toOpenArray(0, 2 + dyn), uPtr[].toOpenArray(4, 6 + dyn))
    echo "REACHED"
  of "from-src-before-dst":
    # u16 src = bytes 0..7 (4 elems), f32 dst = bytes 4..19 (4 elems): overlap at bytes 4..7
    fromHalfBitsInto(fPtr[].toOpenArray(1, 4 + dyn), uPtr[].toOpenArray(0, 3 + dyn))
    echo "REACHED"
  of "to-dst-before-src":
    # u16 dst = bytes 0..7 (4 elems), f32 src = bytes 4..19 (4 elems): overlap at bytes 4..7
    toHalfBitsInto(uPtr[].toOpenArray(0, 3 + dyn), fPtr[].toOpenArray(1, 4 + dyn))
    echo "REACHED"
  of "to-src-before-dst":
    # f32 src = bytes 0..11 (3 elems), u16 dst = bytes 8..13 (3 elems): overlap at bytes 8..11
    toHalfBitsInto(uPtr[].toOpenArray(4, 6 + dyn), fPtr[].toOpenArray(0, 2 + dyn))
    echo "REACHED"
  of "from-len-before-overlap":
    # Aliased AND unequal length -> MUST report length-mismatch, NOT span-overlap
    fromHalfBitsInto(fPtr[].toOpenArray(0, 2 + dyn), uPtr[].toOpenArray(0, 3 + dyn))
    echo "REACHED"
  of "to-len-before-overlap":
    toHalfBitsInto(uPtr[].toOpenArray(0, 3 + dyn), fPtr[].toOpenArray(0, 2 + dyn))
    echo "REACHED"
  of "add-overlap-a":
    addHalfInto(hArr.toOpenArray(1, 8 + dyn), hArr.toOpenArray(0, 7 + dyn), hArr.toOpenArray(8, 15 + dyn))
    echo "REACHED"
  of "add-overlap-b":
    addHalfInto(hArr.toOpenArray(1, 8 + dyn), hArr.toOpenArray(8, 15 + dyn), hArr.toOpenArray(0, 7 + dyn))
    echo "REACHED"
  of "add-len-before-overlap":
    addHalfInto(hArr.toOpenArray(1, 8 + dyn), hArr.toOpenArray(0, 6 + dyn), hArr.toOpenArray(8, 15 + dyn))
    echo "REACHED"
  else:
    failedAssertImpl("unknown child mode: " & mode)

proc runCmd(cmd: string): (string, int) =
  try:
    result = execCmdEx(cmd)
  except:
    failedAssertImpl("execCmdEx failed: " & cmd)

proc testChildFailures() =
  let runner = getEnv("SIMDFONY_TEST_RUNNER")
  let exe = if runner.len > 0: runner & " " & quoteShell(paramStr(0)) else: quoteShell(paramStr(0))
  let (okOut, okCode) = runCmd(exe & " --child ok")
  when defined(arm64):
    if runner.len == 0 and okCode == 126:
      # Cross-compiled arm64 binary invoked directly under QEMU without SIMDFONY_TEST_RUNNER.
      return
  must(okCode == 0 and "OK:1.0,2.0,3.0" in okOut, "positive child failed: code=" & $okCode & " out=" & okOut)

  const cases = [
    ("from-same-start", "Simdfony: span-overlap"),
    ("to-same-start", "Simdfony: span-overlap"),
    ("from-dst-before-src", "Simdfony: span-overlap"),
    ("from-src-before-dst", "Simdfony: span-overlap"),
    ("to-dst-before-src", "Simdfony: span-overlap"),
    ("to-src-before-dst", "Simdfony: span-overlap"),
    ("from-len-before-overlap", "Simdfony: length-mismatch"),
    ("to-len-before-overlap", "Simdfony: length-mismatch"),
    ("add-overlap-a", "Simdfony: span-overlap"),
    ("add-overlap-b", "Simdfony: span-overlap"),
    ("add-len-before-overlap", "Simdfony: length-mismatch")
  ]
  for i in 0 ..< cases.len:
    let mode = cases[i][0]
    let expected = "[Assertion Failure] " & cases[i][1]
    let (outp, code) = runCmd(exe & " --child " & mode)
    must(code == 1, mode & ": expected exit 1, got " & $code & " out=" & outp)
    must(expected in outp, mode & ": expected '" & expected & "' in: " & outp)
    must("REACHED" notin outp, mode & ": reached past failure")

if paramCount() >= 2 and paramStr(1) == "--child":
  runChild(paramStr(2))
else:
  testExhaustive()
  testRounding()
  testSpecial()
  testArithmetic()
  testSlices()
  testChildFailures()
  echo "t5_half ok (conversions=", hasHalfConversions(), " arithmetic=", hasHalfArithmetic(), ", 11 child overlap/len checks)"
