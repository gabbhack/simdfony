## T4b tests for `simdfony/f32` (`axpy`, `axpyWith`, `tryAxpy`, `tryAxpyWithin`,
## `dotFast`, `dotFastWith`, `dotOrdered`, `dotWide`) (§4.3, §5.1, §5.3, §6, §9.2, §10.1).
##
## Portable across x86-64, arm64, and riscv64 (zero `std/osproc`/`std/posix` dependency).
## Child-process `-d:noAssertions` failure tests live in `tests/t4b_f32_child.nim`.
import std/[assertions, syncio]
import simdfony/[execution, f32]
import simdfony/private/[facts, plan]
import simdfony/private/trusted/bits
when flagNativeBackend and not flagScalar and currentArch == archAmd64:
  import simdfony/private/trusted/f32ops

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

const allExecs = [autoSelect, reference, max128, max256, max512]

# Independent single-element noinline scalar oracles (§6.2, §10.1).
func oracleAxpyElem(yi, xi, a: float32): float32 {.noinline.} =
  yi + a * xi

func oracleMul32(a, b: float32): float32 {.noinline.} =
  a * b

func oracleAdd32(a, b: float32): float32 {.noinline.} =
  a + b

func abs64(v: float64): float64 {.inline.} =
  if v < 0.0:
    -v
  else:
    v

func isNan32(x: float32): bool {.inline.} =
  x != x

func isInf32(x: float32): bool {.inline.} =
  (floatBits(x) and 0x7fffffff'u32) == 0x7f800000'u32

func isPosZero32(x: float32): bool {.inline.} =
  floatBits(x) == 0x00000000'u32

func isPosZero64(x: float64): bool {.inline.} =
  floatWord(x) == 0x0000000000000000'u64

func makeNan32(): float32 {.inline.} =
  floatFromBits(0x7fc00001'u32)

func makePosInf32(): float32 {.inline.} =
  floatFromBits(0x7f800000'u32)

func makeNegInf32(): float32 {.inline.} =
  floatFromBits(0xff800000'u32)

func makeNegZero32(): float32 {.inline.} =
  floatFromBits(0x80000000'u32)

func makeMinSubnormal32(): float32 {.inline.} =
  floatFromBits(0x00000001'u32)

func gammaBound(k: int, u: float64): float64 =
  let ku = float64(k) * u
  ku / (1.0 - ku)

# Parameterized fill avoids PIN e5cbbd77 Shoggoth float32-literal splat bug in test setup.
proc fillF32(dst: var openArray[float32], val: float32) {.noinline.} =
  for i in 0 ..< dst.len:
    dst[i] = val

# --- Signature checks (§4.3: exact func types, no default Execution param) ---

proc testSignatures() =
  let pAxpy:
    proc(y: var openArray[float32], x: openArray[float32], a: float32) {.nimcall.} =
    axpy
  let pAxpyWith: proc(
    exec: Execution, y: var openArray[float32], x: openArray[float32], a: float32
  ) {.nimcall.} = axpyWith
  let pTryAxpy:
    proc(y: var openArray[float32], x: openArray[float32], a: float32): bool {.nimcall.} =
    tryAxpy
  let pTryAxpyWithin:
    proc(buf: var openArray[float32], dst, src, n: int, a: float32): bool {.nimcall.} =
    tryAxpyWithin
  let pDotFast: proc(x, y: openArray[float32]): float32 {.nimcall.} = dotFast
  let pDotFastWith: proc(exec: Execution, x, y: openArray[float32]): float32 {.nimcall.} =
    dotFastWith
  let pDotOrdered: proc(x, y: openArray[float32]): float32 {.nimcall.} = dotOrdered
  let pDotWide: proc(x, y: openArray[float32]): float64 {.nimcall.} = dotWide

  var y = [1.0'f32, 2.0'f32, 3.0'f32]
  let x = [4.0'f32, 5.0'f32, 6.0'f32]
  pAxpy(y, x, 2.0'f32)
  must(y == [9.0'f32, 12.0'f32, 15.0'f32], "pAxpy callback")
  pAxpyWith(reference, y, x, -1.0'f32)
  must(y == [5.0'f32, 7.0'f32, 9.0'f32], "pAxpyWith callback")
  must(pTryAxpy(y, y, 1.0'f32), "pTryAxpy identical")
  must(y == [10.0'f32, 14.0'f32, 18.0'f32], "pTryAxpy identical result")
  must(pTryAxpyWithin(y, 0, 2, 1, 0.5'f32), "pTryAxpyWithin callback")
  must(y[0] == 19.0'f32, "pTryAxpyWithin result")
  must(pDotFast(x, x) == 77.0'f32, "pDotFast callback")
  must(pDotFastWith(max128, x, x) == 77.0'f32, "pDotFastWith callback")
  must(pDotOrdered(x, x) == 77.0'f32, "pDotOrdered callback")
  must(pDotWide(x, x) == 77.0'f64, "pDotWide callback")

# --- tryAxpy and tryAxpyWithin ---

proc testTryAxpyAndWithin() =
  # tryAxpy: disjoint, identical, empty, unequal, partial overlap (both directions)
  var a = default(array[72, float32])
  var b = default(array[72, float32])
  for i in 0 ..< a.len:
    a[i] = float32(i + 1)
    b[i] = float32(2 * i - 5)

  let savedA = a
  # Unequal lengths: must return false and not write
  must(
    not tryAxpy(a.toOpenArray(0, 15), b.toOpenArray(0, 14), 3.0'f32),
    "tryAxpy shorter x",
  )
  must(
    not tryAxpy(a.toOpenArray(0, 14), b.toOpenArray(0, 15), 3.0'f32), "tryAxpy longer x"
  )
  must(
    not tryAxpy(a.toOpenArray(0, 0), b.toOpenArray(0, -1), 3.0'f32),
    "tryAxpy empty vs 1",
  )
  must(
    not tryAxpy(a.toOpenArray(0, -1), b.toOpenArray(0, 0), 3.0'f32),
    "tryAxpy 1 vs empty",
  )
  # Partial overlap in both directions (short and wide)
  must(
    not tryAxpy(a.toOpenArray(1, 5), a.toOpenArray(0, 4), 1.0'f32), "tryAxpy A2 overlap"
  )
  must(
    not tryAxpy(a.toOpenArray(0, 4), a.toOpenArray(1, 5), 1.0'f32),
    "tryAxpy A2 reversed",
  )
  must(
    not tryAxpy(a.toOpenArray(3, 66), a.toOpenArray(0, 63), 1.0'f32),
    "tryAxpy wide overlap",
  )
  must(
    not tryAxpy(a.toOpenArray(0, 63), a.toOpenArray(3, 66), 1.0'f32),
    "tryAxpy wide reversed",
  )
  # Unequal + overlap
  must(
    not tryAxpy(a.toOpenArray(0, 10), a.toOpenArray(2, 8), 1.0'f32),
    "tryAxpy unequal+overlap",
  )
  must(a == savedA, "tryAxpy must make zero writes on any error")

  # Empty spans: always succeeds with zero writes
  must(
    tryAxpy(a.toOpenArray(0, -1), a.toOpenArray(0, -1), 9.0'f32),
    "tryAxpy empty identical",
  )
  must(
    tryAxpy(a.toOpenArray(5, 4), b.toOpenArray(10, 9), 9.0'f32),
    "tryAxpy empty disjoint",
  )
  must(a == savedA, "tryAxpy empty leaves buffer intact")

  # Identical spans: allowed and exact
  must(
    tryAxpy(a.toOpenArray(1, 64), a.toOpenArray(1, 64), 2.0'f32),
    "tryAxpy identical len 64",
  )
  must(a[0] == savedA[0], "tryAxpy left sentinel")
  for i in 1 .. 64:
    must(a[i] == savedA[i] * 3.0'f32, "tryAxpy identical value at " & $i)
  for i in 65 ..< a.len:
    must(a[i] == savedA[i], "tryAxpy right sentinel")

  # tryAxpyWithin: exhaustive boundary, overflow, overlap, identical, adjacent
  var buf = default(array[80, float32])
  for i in 0 ..< buf.len:
    buf[i] = float32(i + 1)
  let savedBuf = buf

  # n == 0 valid edge cases (including dst/src == buf.len and empty buffer)
  must(tryAxpyWithin(buf, 0, 0, 0, 5.0'f32), "within n=0 at 0")
  must(tryAxpyWithin(buf, buf.len, buf.len, 0, 5.0'f32), "within n=0 at len")
  must(tryAxpyWithin(buf, 0, buf.len, 0, 5.0'f32), "within n=0 mixed ends")
  must(tryAxpyWithin(buf, buf.len, 0, 0, 5.0'f32), "within n=0 mixed ends reversed")
  var emptyBuf = default(array[0, float32])
  must(tryAxpyWithin(emptyBuf, 0, 0, 0, 1.0'f32), "within empty buf n=0")
  must(not tryAxpyWithin(emptyBuf, 0, 0, 1, 1.0'f32), "within empty buf n=1")
  must(not tryAxpyWithin(emptyBuf, 1, 0, 0, 1.0'f32), "within empty buf dst=1")

  # Out of bounds & integer overflow (low(int), high(int), dst+n overflow)
  must(not tryAxpyWithin(buf, -1, 0, 0, 1.0'f32), "within dst=-1 n=0")
  must(not tryAxpyWithin(buf, 0, -1, 0, 1.0'f32), "within src=-1 n=0")
  must(not tryAxpyWithin(buf, buf.len + 1, 0, 0, 1.0'f32), "within dst>len n=0")
  must(not tryAxpyWithin(buf, 0, buf.len + 1, 0, 1.0'f32), "within src>len n=0")
  must(not tryAxpyWithin(buf, 0, 0, -1, 1.0'f32), "within n=-1")
  must(not tryAxpyWithin(buf, 0, 0, buf.len + 1, 1.0'f32), "within n>len")
  must(not tryAxpyWithin(buf, low(int), 0, 1, 1.0'f32), "within dst=low(int)")
  must(not tryAxpyWithin(buf, 0, low(int), 1, 1.0'f32), "within src=low(int)")
  must(not tryAxpyWithin(buf, 0, 0, low(int), 1.0'f32), "within n=low(int)")
  must(not tryAxpyWithin(buf, high(int), 0, 1, 1.0'f32), "within dst=high(int)")
  must(not tryAxpyWithin(buf, 0, high(int), 1, 1.0'f32), "within src=high(int)")
  must(not tryAxpyWithin(buf, 0, 0, high(int), 1.0'f32), "within n=high(int)")
  must(not tryAxpyWithin(buf, high(int) - 2, 0, 4, 1.0'f32), "within dst+n overflow")
  must(not tryAxpyWithin(buf, 0, high(int) - 2, 4, 1.0'f32), "within src+n overflow")

  # Partial overlap in both directions (A2 + wide + 1-element shift)
  must(not tryAxpyWithin(buf, 1, 0, 5, 1.0'f32), "within A2 overlap")
  must(not tryAxpyWithin(buf, 0, 1, 5, 1.0'f32), "within A2 overlap reversed")
  must(not tryAxpyWithin(buf, 1, 0, 64, 1.0'f32), "within wide overlap 1")
  must(not tryAxpyWithin(buf, 0, 1, 64, 1.0'f32), "within wide overlap 1 rev")
  must(not tryAxpyWithin(buf, 63, 0, 64, 1.0'f32), "within overlap by 1 elem")
  must(not tryAxpyWithin(buf, 10, 15, 20, 1.0'f32), "within overlap mid")
  must(buf == savedBuf, "tryAxpyWithin must make zero writes on any error")

  # Adjacent disjoint in both directions
  must(tryAxpyWithin(buf, 5, 35, 30, 2.0'f32), "within adjacent dst < src")
  for i in 0 ..< buf.len:
    if i >= 5 and i < 35:
      must(buf[i] == savedBuf[i] + 2.0'f32 * savedBuf[i + 30], "within adj1 at " & $i)
    else:
      must(buf[i] == savedBuf[i], "within adj1 untouched at " & $i)

  buf = savedBuf
  must(tryAxpyWithin(buf, 35, 5, 30, 3.0'f32), "within adjacent dst > src")
  for i in 0 ..< buf.len:
    if i >= 35 and i < 65:
      must(buf[i] == savedBuf[i] + 3.0'f32 * savedBuf[i - 30], "within adj2 at " & $i)
    else:
      must(buf[i] == savedBuf[i], "within adj2 untouched at " & $i)

  # Identical within
  buf = savedBuf
  must(tryAxpyWithin(buf, 7, 7, 33, 4.0'f32), "within identical len 33")
  for i in 0 ..< buf.len:
    if i >= 7 and i < 40:
      must(buf[i] == savedBuf[i] * 5.0'f32, "within identical at " & $i)
    else:
      must(buf[i] == savedBuf[i], "within identical untouched at " & $i)

# --- dotOrdered & dotWide numerical contracts (§5.3, §10.1) ---

proc testDotOrderedAndWide() =
  # Empty slices -> +0.0 with exact positive-zero sign bit
  var empty = default(array[0, float32])
  must(isPosZero32(dotOrdered(empty, empty)), "dotOrdered empty -> +0.0'f32")
  must(isPosZero64(dotWide(empty, empty)), "dotWide empty -> +0.0'f64")
  for exec in allExecs:
    must(isPosZero32(dotFastWith(exec, empty, empty)), "dotFastWith empty -> +0.0'f32")
  must(isPosZero32(dotFast(empty, empty)), "dotFast empty -> +0.0'f32")

  # Canonical §5.3 / §10.1 cancellation test
  let cX = [16777216.0'f32, 1.0'f32, -16777216.0'f32]
  let cY = [1.0'f32, 1.0'f32, 1.0'f32]
  must(dotOrdered(cX, cY) == 0.0'f32, "dotOrdered cancellation must equal 0")
  must(dotWide(cX, cY) == 1.0'f64, "dotWide cancellation must equal 1")

  # Canonical §5.3 / §10.1 anti-FMA test:
  # (1 + 2^-13) * (1 - 2^-13) = 1 - 2^-26 -> rounds to 1.0'f32 separately,
  # so -1.0'f32 + 1.0'f32 == 0.0'f32. FMA would yield -2^-26 != 0.
  let fmaX = [-1.0'f32, 1.0001220703125'f32]
  let fmaY = [1.0'f32, 0.9998779296875'f32]
  must(dotOrdered(fmaX, fmaY) == 0.0'f32, "dotOrdered anti-FMA must equal 0 (no FMA)")
  let wideResidual = dotWide(fmaX, fmaY)
  must(
    wideResidual < 0.0 and abs64(wideResidual - (-1.4901161193847656e-8)) < 1e-20,
    "dotWide anti-FMA residual must be exact -2^-26",
  )

  # Long anti-FMA & cancellation array (len 65) to catch any unwanted auto-vectorization/FMA
  var longX = default(array[65, float32])
  var longY = default(array[65, float32])
  for i in 0 ..< 32:
    longX[2 * i] = -1.0'f32
    longY[2 * i] = 1.0'f32
    longX[2 * i + 1] = 1.0001220703125'f32
    longY[2 * i + 1] = 0.9998779296875'f32
  longX[64] = 0.0'f32
  longY[64] = 1.0'f32
  must(dotOrdered(longX, longY) == 0.0'f32, "long dotOrdered anti-FMA must equal 0")
  must(
    abs64(dotWide(longX, longY) - (-32.0 * 1.4901161193847656e-8)) < 1e-18,
    "long dotWide anti-FMA",
  )

  # Long left-to-right cancellation: [2^24, 1, 1, ..., 1 (63 times), -2^24]
  var cancelX = default(array[65, float32])
  var cancelY = default(array[65, float32])
  fillF32(cancelX, 1.0'f32)
  fillF32(cancelY, 1.0'f32)
  cancelX[0] = 16777216.0'f32
  cancelX[64] = -16777216.0'f32
  must(
    dotOrdered(cancelX, cancelY) == 0.0'f32,
    "long dotOrdered left-to-right cancellation",
  )
  must(dotWide(cancelX, cancelY) == 63.0'f64, "long dotWide preserves 63")

  # dotOrdered exact bit-match against independent noinline left-fold oracle
  var seqX = default(array[131, float32])
  var seqY = default(array[131, float32])
  var state = 0x12345678'u32
  for i in 0 ..< seqX.len:
    state = state * 1664525'u32 + 1013904223'u32
    seqX[i] = float32(int32(state and 0xffff'u32) - 32768) / 1024.0'f32
    state = state * 1664525'u32 + 1013904223'u32
    seqY[i] = float32(int32(state and 0xffff'u32) - 32768) / 1024.0'f32
  var expected = 0.0'f32
  for i in 0 ..< seqX.len:
    expected = oracleAdd32(expected, oracleMul32(seqX[i], seqY[i]))
  must(
    floatBits(dotOrdered(seqX, seqY)) == floatBits(expected),
    "dotOrdered must bit-match independent noinline left fold",
  )

  # dotWide pre-mul widening: avoids float32 overflow & underflow
  let huge = [1.0e30'f32, 1.0e30'f32]
  let wHuge = dotWide(huge, huge)
  must(wHuge > 1.99e60 and wHuge < 2.01e60, "dotWide avoids binary32 overflow")

  let tiny = [1.0e-30'f32, 1.0e-30'f32]
  let wTiny = dotWide(tiny, tiny)
  must(wTiny > 1.99e-60 and wTiny < 2.01e-60, "dotWide avoids binary32 underflow")

  # Signed zero fold from +0.0'f32
  let negZ = [makeNegZero32()]
  let one = [1.0'f32]
  must(isPosZero32(dotOrdered(negZ, one)), "dotOrdered([-0], [1]) == +0.0'f32")
  must(isPosZero64(dotWide(negZ, one)), "dotWide([-0], [1]) == +0.0'f64")

  # Arbitrary overlap allowed for dotOrdered, dotWide, and dotFast
  var ov = default(array[40, float32])
  for i in 0 ..< ov.len:
    ov[i] = float32(i + 1)
  let s1 = ov.toOpenArray(0, 31)
  let s2 = ov.toOpenArray(3, 34)
  var refSum = 0.0'f64
  for i in 0 ..< 32:
    refSum = refSum + float64(s1[i]) * float64(s2[i])
  must(dotOrdered(s1, s2) == float32(refSum), "dotOrdered partial overlap")
  must(dotWide(s1, s2) == refSum, "dotWide partial overlap")
  for exec in allExecs:
    must(dotFastWith(exec, s1, s2) == float32(refSum), "dotFastWith partial overlap")
    must(
      dotFastWith(exec, s1, s1) == float32(dotWide(s1, s1)),
      "dotFastWith identical overlap",
    )

# --- Exhaustive lengths (0..257, 521, 1025) & offsets (0, 1, 7) across all Execution modes ---

proc testLengthsAndOffsets() =
  const maxN = 1025
  const pad = 16
  var xBuf = newSeq[float32](maxN + 2 * pad)
  var yBuf = newSeq[float32](maxN + 2 * pad)
  var yInit = newSeq[float32](maxN + 2 * pad)

  # Fill with exact small dyadic/integer values so dot & axpy are exact in binary32
  for i in 0 ..< xBuf.len:
    xBuf[i] = float32((i mod 7) - 3) * 0.5'f32
    yInit[i] = float32((i mod 11) - 5) * 0.25'f32

  var lengths = newSeq[int](0)
  for n in 0 .. 257:
    lengths.add n
  lengths.add 521
  lengths.add 1025

  const offsets = [0, 1, 7]
  const alpha = 1.5'f32
  const sentinel = -12345.5'f32

  for oIdx in 0 ..< offsets.len:
    let off = offsets[oIdx]
    for lIdx in 0 ..< lengths.len:
      let n = lengths[lIdx]
      # For offsets 1 and 7, test a representative dense set + all boundary sizes to stay fast
      if off != 0 and n > 68 and n != 127 and n != 128 and n != 129 and n != 255 and
          n != 256 and n != 257 and n != 521 and n != 1025:
        continue

      let lo = pad + off
      let hi = lo + n - 1
      let xs = xBuf.toOpenArray(lo, hi)

      var expectedDot = 0.0'f64
      for i in 0 ..< n:
        expectedDot = expectedDot + float64(xBuf[lo + i]) * float64(yInit[lo + i])

      # dotFast / dotFastWith / dotOrdered / dotWide across all modes
      let ysRead = yInit.toOpenArray(lo, hi)
      must(dotWide(xs, ysRead) == expectedDot, "dotWide len=" & $n & " off=" & $off)
      must(
        dotOrdered(xs, ysRead) == float32(expectedDot),
        "dotOrdered len=" & $n & " off=" & $off,
      )
      must(
        dotFast(xs, ysRead) == float32(expectedDot),
        "dotFast len=" & $n & " off=" & $off,
      )
      for exec in allExecs:
        let got = dotFastWith(exec, xs, ysRead)
        must(
          got == float32(expectedDot),
          "dotFastWith mismatch exec=" & $ord(exec) & " len=" & $n & " off=" & $off,
        )

      # axpy / axpyWith disjoint + sentinel checks
      for exec in allExecs:
        fillF32(yBuf, sentinel)
        for i in 0 ..< n:
          yBuf[lo + i] = yInit[lo + i]
        axpyWith(exec, yBuf.toOpenArray(lo, hi), xs, alpha)
        for i in 0 ..< lo:
          must(yBuf[i] == sentinel, "axpy left sentinel corrupted")
        for i in 0 ..< n:
          let exp = oracleAxpyElem(yInit[lo + i], xBuf[lo + i], alpha)
          must(
            yBuf[lo + i] == exp,
            "axpy mismatch exec=" & $ord(exec) & " len=" & $n & " off=" & $off & " i=" &
              $i,
          )
        for i in lo + n ..< yBuf.len:
          must(yBuf[i] == sentinel, "axpy right sentinel corrupted")

      # Exercise the native four-lane controls independently of plan selection.
      when flagNativeBackend and not flagScalar and currentArch == archAmd64:
        must(
          dotNative4(xs, ysRead) == float32(expectedDot),
          "dotNative4 len=" & $n & " off=" & $off,
        )
        for same in [false, true]:
          fillF32(yBuf, sentinel)
          for i in 0 ..< n:
            yBuf[lo + i] = ysRead[i]
          if same:
            axpyNative4(yBuf.toOpenArray(lo, hi), yBuf.toOpenArray(lo, hi), alpha)
          else:
            axpyNative4(yBuf.toOpenArray(lo, hi), xs, alpha)
          must(
            yBuf[lo - 1] == sentinel and yBuf[lo + n] == sentinel,
            "axpyNative4 sentinel",
          )
          for i in 0 ..< n:
            let xi =
              if same:
                ysRead[i]
              else:
                xs[i]
            must(
              yBuf[lo + i] == oracleAxpyElem(ysRead[i], xi, alpha),
              "axpyNative4 same=" & $same & " len=" & $n & " off=" & $off & " i=" & $i,
            )

      # axpyWith identical spans (y == x) across all modes
      if n <= 68 or n == 257 or n == 521 or n == 1025:
        for exec in allExecs:
          fillF32(yBuf, sentinel)
          for i in 0 ..< n:
            yBuf[lo + i] = yInit[lo + i]
          axpyWith(exec, yBuf.toOpenArray(lo, hi), yBuf.toOpenArray(lo, hi), alpha)
          must(
            yBuf[lo - 1] == sentinel and yBuf[lo + n] == sentinel,
            "axpy identical sentinel corrupted",
          )
          for i in 0 ..< n:
            let exp = oracleAxpyElem(yInit[lo + i], yInit[lo + i], alpha)
            must(
              yBuf[lo + i] == exp,
              "axpy identical mismatch exec=" & $ord(exec) & " len=" & $n & " i=" & $i,
            )

# --- dotFast & axpy non-dyadic accuracy bound (§10.1: gamma(2n+2) * sum(|x_i * y_i|)) ---

proc testAccuracyBounds() =
  const u32 = 5.960464477539063e-8 # 2^-24
  const u64 = 1.1102230246251565e-16 # 2^-53
  const testLens =
    [1, 3, 4, 7, 8, 15, 16, 17, 31, 32, 33, 63, 64, 65, 129, 257, 521, 1025]

  var state = 0x9e3779b9'u32
  var x = newSeq[float32](1025)
  var y = newSeq[float32](1025)
  for i in 0 ..< x.len:
    state = state * 1664525'u32 + 1013904223'u32
    x[i] = float32(int32(state and 0x7ffff'u32) - 262144) / 131073.0'f32
    state = state * 1664525'u32 + 1013904223'u32
    y[i] = float32(int32(state and 0x7ffff'u32) - 262144) / 131071.0'f32

  for lIdx in 0 ..< testLens.len:
    let n = testLens[lIdx]
    let xs = x.toOpenArray(0, n - 1)
    let ys = y.toOpenArray(0, n - 1)
    let wide = dotWide(xs, ys)
    var absSum = 0.0'f64
    for i in 0 ..< n:
      absSum = absSum + abs64(float64(xs[i]) * float64(ys[i]))
    let bound =
      (gammaBound(2 * n + 2, u32) + gammaBound(n, u64)) * absSum * (1.0 + 1e-12)

    for exec in allExecs:
      let got = dotFastWith(exec, xs, ys)
      let err = abs64(float64(got) - wide)
      must(
        err <= bound,
        "dotFast accuracy bound exceeded: exec=" & $ord(exec) & " n=" & $n & " err=" &
          $err & " bound=" & $bound,
      )

    # Also verify axpy non-dyadic values (allowing FMA vs separate rounding: <= 1.5 ulp)
    let a = 1.3333334'f32
    for exec in allExecs:
      var dst = newSeq[float32](n)
      for i in 0 ..< n:
        dst[i] = y[i]
      axpyWith(exec, dst, xs, a)
      for i in 0 ..< n:
        let exact64 = float64(y[i]) + float64(a) * float64(x[i])
        let tol =
          2.0 * u32 * (abs64(float64(y[i])) + abs64(float64(a) * float64(x[i]))) +
          1.0e-37
        must(
          abs64(float64(dst[i]) - exact64) <= tol,
          "axpy non-dyadic accuracy exceeded at exec=" & $ord(exec) & " i=" & $i,
        )

# --- Special IEEE-754 values (±0, NaN, Inf, subnormals) ---

proc testSpecialIeeeValues() =
  const specialLens = [1, 3, 4, 7, 8, 15, 16, 17, 33]
  for lIdx in 0 ..< specialLens.len:
    let n = specialLens[lIdx]
    var x = newSeq[float32](n)
    var y = newSeq[float32](n)

    # 1. NaN propagation at first, middle, and last (tail) positions
    let positions =
      if n == 1:
        @[0]
      elif n == 3:
        @[0, 1, 2]
      else:
        @[0, n div 2, n - 1]
    for pIdx in 0 ..< positions.len:
      let pos = positions[pIdx]
      fillF32(x, 1.0'f32)
      fillF32(y, 2.0'f32)
      x[pos] = makeNan32()
      must(isNan32(dotOrdered(x, y)), "dotOrdered NaN propagation")
      must(dotWide(x, y) != dotWide(x, y), "dotWide NaN propagation")
      for exec in allExecs:
        must(isNan32(dotFastWith(exec, x, y)), "dotFastWith NaN propagation")
        var dst = y
        axpyWith(exec, dst, x, 2.0'f32)
        must(isNan32(dst[pos]), "axpyWith NaN propagation at pos")
        for i in 0 ..< n:
          if i != pos:
            must(dst[i] == 4.0'f32, "axpyWith non-NaN lane intact")

    # 2. +Inf and -Inf propagation
    fillF32(x, 1.0'f32)
    fillF32(y, 1.0'f32)
    x[n - 1] = makePosInf32()
    must(isInf32(dotOrdered(x, y)) and dotOrdered(x, y) > 0.0'f32, "dotOrdered +Inf")
    must(dotWide(x, y) > 1.0e300, "dotWide +Inf")
    for exec in allExecs:
      let r = dotFastWith(exec, x, y)
      must(isInf32(r) and r > 0.0'f32, "dotFastWith +Inf")
      var dst = y
      axpyWith(exec, dst, x, 1.0'f32)
      must(isInf32(dst[n - 1]) and dst[n - 1] > 0.0'f32, "axpyWith +Inf")

    if n >= 2:
      x[0] = makeNegInf32()
      x[n - 1] = makePosInf32()
      must(isNan32(dotOrdered(x, y)), "dotOrdered -Inf + +Inf -> NaN")
      must(dotWide(x, y) != dotWide(x, y), "dotWide -Inf + +Inf -> NaN")
      for exec in allExecs:
        must(isNan32(dotFastWith(exec, x, y)), "dotFastWith -Inf + +Inf -> NaN")

    # 3. Subnormals (verify no FTZ/DAZ)
    let sub = makeMinSubnormal32()
    fillF32(x, sub)
    fillF32(y, 1.0'f32)
    let expSub = float32(n) * sub
    must(dotOrdered(x, y) == expSub, "dotOrdered subnormal")
    must(dotWide(x, y) == float64(n) * float64(sub), "dotWide subnormal")
    for exec in allExecs:
      must(dotFastWith(exec, x, y) == expSub, "dotFastWith subnormal")
      var dst = newSeq[float32](n)
      fillF32(dst, sub)
      axpyWith(exec, dst, x, 1.0'f32)
      for i in 0 ..< n:
        must(dst[i] == 2.0'f32 * sub, "axpyWith subnormal (no FTZ)")

    # 4. Signed zeros
    fillF32(x, makeNegZero32())
    fillF32(y, 1.0'f32)
    must(dotOrdered(x, y) == 0.0'f32, "dotOrdered -0")
    must(dotWide(x, y) == 0.0'f64, "dotWide -0")
    for exec in allExecs:
      must(dotFastWith(exec, x, y) == 0.0'f32, "dotFastWith -0")
      var dst = newSeq[float32](n)
      fillF32(dst, makeNegZero32())
      axpyWith(exec, dst, x, 1.0'f32)
      for i in 0 ..< n:
        must(dst[i] == 0.0'f32, "axpyWith -0")

# --- -d:simdfonyTracePlan probe and path verification (§6.1, §10.1) ---

proc testTracePlanChecks() =
  when flagTracePlan:
    const
      buildX86C = BuildFacts(
        arch: archAmd64,
        backend: backendC,
        release: true,
        scalarOnly: false,
        scalableEnabled: false,
        canProbeX86: true,
        canProbeSve: false,
        hasStaticRvv: false,
        hasSse2: true,
        hasNeon: false,
        hasSwar: false,
        hasVbmi2Kernel: true,
      )
      buildX86Native = BuildFacts(
        arch: archAmd64,
        backend: backendNative,
        release: true,
        scalarOnly: false,
        scalableEnabled: false,
        canProbeX86: false,
        canProbeSve: false,
        hasStaticRvv: false,
        hasSse2: false,
        hasNeon: false,
        hasSwar: true,
        hasVbmi2Kernel: false,
      )
      buildArmSve = BuildFacts(
        arch: archArm64,
        backend: backendC,
        release: true,
        scalarOnly: false,
        scalableEnabled: true,
        canProbeX86: false,
        canProbeSve: true,
        hasStaticRvv: false,
        hasSse2: false,
        hasNeon: true,
        hasSwar: false,
        hasVbmi2Kernel: false,
      )
      buildRvv = BuildFacts(
        arch: archRiscv64,
        backend: backendC,
        release: true,
        scalarOnly: false,
        scalableEnabled: true,
        canProbeX86: false,
        canProbeSve: false,
        hasStaticRvv: true,
        hasSse2: false,
        hasNeon: false,
        hasSwar: false,
        hasVbmi2Kernel: false,
      )

    var t = default(PlanTrace)
    for op in [f32OpAxpy, f32OpDotFast]:
      # Zero probes on empty, reference, short (< 8 on x86), max128, native, RVV, max512-SVE
      must(
        traceF32(t, buildX86C, cpuAvx512Full, autoSelect, 0, op) == f32Plain,
        "trace empty",
      )
      must(
        traceF32(t, buildX86C, cpuAvx512Full, reference, 1024, op) == f32Plain,
        "trace ref",
      )
      must(
        traceF32(t, buildX86C, cpuAvx512Full, autoSelect, 3, op) == f32Plain,
        "trace len 3",
      )
      must(
        traceF32(t, buildX86C, cpuAvx512Full, autoSelect, 7, op) == f32Block4,
        "trace len 7",
      )
      must(
        traceF32(t, buildX86C, cpuAvx512Full, max128, 1024, op) == f32Block4,
        "trace max128",
      )
      must(
        traceF32(t, buildX86Native, cpuNone, autoSelect, 1024, op) == f32Plain,
        "trace native autoSelect",
      )
      must(
        traceF32(t, buildX86Native, cpuNone, max128, 1024, op) == f32Plain,
        "trace native max128",
      )
      must(
        traceF32(t, buildX86Native, cpuNone, max512, 1024, op) == f32Plain,
        "trace native max512",
      )
      must(
        traceF32(t, buildArmSve, cpuArmSve, max512, 1024, op) == f32Block4,
        "trace max512 no SVE",
      )
      must(
        traceF32(t, buildRvv, cpuRvv, autoSelect, 64, op) == f32Rvv,
        "trace autoSelect RVV",
      )
      must(
        traceF32(t, buildRvv, cpuRvv, max512, 64, op) == f32Plain, "trace max512 no RVV"
      )
    must(t.probeCalls == 0, "expected 0 probes across all non-probing f32 paths")

    # Exactly 1 probe per eligible call
    must(
      traceF32(t, buildX86C, cpuAvx512Bw, autoSelect, 16, f32OpAxpy) == f32Block16,
      "trace 512 axpy",
    )
    must(
      t.probeCalls == 1 and t.lastFamily == planF32 and t.lastPathId == ord(f32Block16),
      "1 probe for 512 axpy",
    )
    must(
      traceF32(t, buildX86C, cpuAvx512Bw, max256, 64, f32OpDotFast) == f32Block8Fma,
      "trace max256 dot",
    )
    must(
      t.probeCalls == 2 and t.lastPathId == ord(f32Block8Fma),
      "2nd probe for max256 dot",
    )
    must(
      traceF32(t, buildArmSve, cpuArmSve, autoSelect, 4, f32OpDotFast) == f32Sve,
      "trace SVE dot",
    )
    must(t.probeCalls == 3 and t.lastPathId == ord(f32Sve), "3rd probe for SVE dot")

    # Also exercise currentBuild trace
    t.reset()
    must(
      traceF32(t, currentBuild, cpuNone, reference, 256, f32OpAxpy) == f32Plain,
      "live ref",
    )
    must(
      traceF32(t, currentBuild, cpuNone, autoSelect, 0, f32OpDotFast) == f32Plain,
      "live empty",
    )
    must(t.probeCalls == 0, "live ref/empty zero probes")

testSignatures()
testTryAxpyAndWithin()
testDotOrderedAndWide()
testLengthsAndOffsets()
testAccuracyBounds()
testSpecialIeeeValues()
testTracePlanChecks()
echo "t4b_f32 ok (signatures + try* + dotOrdered/dotWide + lengths/offsets + accuracy + IEEE + tracePlan)"
