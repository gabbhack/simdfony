## T5 benchmark for `compress` and `half` (§4.2, §9.2 T5, §10.3).
## Compares:
## 1. `Pack.compress` vs portable scalar compaction loop across widths and mask densities.
## 2. `half` (`fromHalfBits`, `toHalfBits`, `addHalf`) across scalar, `Pack` (static-only,
##    zero runtime CPU probe), and hoisted whole-slice `*Into` (single capability check).
## Verifies every output element outside the timer.
##
## Usage:
##   v2_compress_half [--smoke]
import std/[assertions, cmdline, monotimes, syncio]
import simdfony/[packs, half]

const Seed = 0x20261225_517CC1B7'u64

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

proc sortInts(xs: var openArray[int64]) =
  for i in 1 ..< xs.len:
    let key = xs[i]
    var j = i - 1
    while j >= 0 and xs[j] > key:
      xs[j + 1] = xs[j]
      dec j
    xs[j + 1] = key

proc summarize(samples: var seq[int64]): tuple[med, iqr: float64] =
  sortInts(samples)
  let n = samples.len
  let med =
    if (n and 1) == 1:
      float64(samples[n div 2])
    else:
      0.5 * float64(samples[n div 2 - 1] + samples[n div 2])
  let q1 = float64(samples[n div 4])
  let q3 = float64(samples[(3 * n) div 4])
  (med: med, iqr: q3 - q1)

proc nextRng(state: var uint64): uint64 {.inline.} =
  state = state * 6364136223846793005'u64 + 1442695040888963407'u64
  state

proc reportRow(
    name: string, bytesProcessed, elems, rounds: int, samples: var seq[int64]
) =
  let (medTotal, iqrTotal) = summarize(samples)
  let nsPerPass = medTotal / float64(rounds)
  let iqrPerPass = iqrTotal / float64(rounds)
  let nsPerElem = nsPerPass / float64(max(1, elems))
  let gbps =
    if nsPerPass > 0.0:
      float64(bytesProcessed) / nsPerPass
    else:
      0.0
  echo name,
    ",", bytesProcessed, ",", elems, ",", nsPerPass, ",", iqrPerPass, ",", nsPerElem,
    ",", gbps

# --- 1. Compress benchmarks ---

proc portableCompressBytes[N: static[int]](
    dst: var openArray[byte], src: openArray[byte], masks: openArray[uint64]
) {.noinline.} =
  for b in 0 ..< masks.len:
    let base = b * N
    let m = masks[b]
    var j = 0
    for i in 0 ..< N:
      if ((m shr i) and 1'u64) != 0'u64:
        dst[base + j] = src[base + i]
        inc j
    while j < N:
      dst[base + j] = 0'u8
      inc j

proc packCompressBytes[N: static[int]](
    dst: var openArray[byte], src: openArray[byte], masks: openArray[uint64]
) {.noinline.} =
  type V = Pack[N, byte]
  for b in 0 ..< masks.len:
    let base = b * N
    let v = V.load(src, base)
    let m = V.fromBitMask(masks[b])
    dst.store(base, v.compress(m))

proc benchCompressWidth[N: static[int]](
    label: string, numBlocks, keepProb256, trials, rounds: int
) =
  let totalBytes = numBlocks * N
  var src = newSeq[byte](totalBytes)
  var masks = newSeq[uint64](numBlocks)
  var rng = Seed xor uint64(N * 1009 + keepProb256)
  for i in 0 ..< totalBytes:
    src[i] = byte((i * 13 + 7) and 255)
  for b in 0 ..< numBlocks:
    var m = 0'u64
    for i in 0 ..< N:
      let r = int((nextRng(rng) shr 56) and 255'u64)
      if r < keepProb256:
        m = m or (1'u64 shl i)
    masks[b] = m

  var expected = newSeq[byte](totalBytes)
  portableCompressBytes[N](expected, src, masks)

  var dstPort = newSeq[byte](totalBytes)
  var dstPack = newSeq[byte](totalBytes)
  var s = newSeq[int64](trials)

  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    for r in 0 ..< rounds:
      portableCompressBytes[N](dstPort, src, masks)
    let dt = ticks(getMonoTime()) - t0
    for i in 0 ..< totalBytes:
      must(dstPort[i] == expected[i], label & " portable mismatch")
    if t > 0:
      s[t - 1] = dt
  reportRow(label & "_portable", totalBytes, totalBytes, rounds, s)

  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    for r in 0 ..< rounds:
      packCompressBytes[N](dstPack, src, masks)
    let dt = ticks(getMonoTime()) - t0
    for i in 0 ..< totalBytes:
      must(dstPack[i] == expected[i], label & " pack mismatch")
    if t > 0:
      s[t - 1] = dt
  reportRow(label & "_pack", totalBytes, totalBytes, rounds, s)

# --- 2. Half benchmarks (scalar vs Pack vs hoisted *Into slice) ---

func f32Bits(x: float32): uint32 {.inline.} =
  U32x4.reinterpret(F32x4.splat(x))[0]

func sameHalf(a, b: uint16): bool {.inline.} =
  a == b or ((a and 0x7e00'u16) == 0x7e00'u16 and (b and 0x7e00'u16) == 0x7e00'u16)

proc halfUnpackScalar(
    dst: var openArray[float32], src: openArray[uint16]
) {.noinline.} =
  for i in 0 ..< src.len:
    dst[i] = fromHalfBits(src[i])

proc halfUnpackPack(dst: var openArray[float32], src: openArray[uint16]) {.noinline.} =
  var i = 0
  while i <= src.len - 16:
    dst.store(i, fromHalfBits(U16x16.load(src, i)))
    inc i, 16
  while i < src.len:
    dst[i] = fromHalfBits(src[i])
    inc i

proc halfPackScalar(dst: var openArray[uint16], src: openArray[float32]) {.noinline.} =
  for i in 0 ..< src.len:
    dst[i] = toHalfBits(src[i])

proc halfPackPack(dst: var openArray[uint16], src: openArray[float32]) {.noinline.} =
  var i = 0
  while i <= src.len - 16:
    dst.store(i, toHalfBits(F32x16.load(src, i)))
    inc i, 16
  while i < src.len:
    dst[i] = toHalfBits(src[i])
    inc i

proc halfAddScalar(dst: var openArray[uint16], a, b: openArray[uint16]) {.noinline.} =
  for i in 0 ..< a.len:
    dst[i] = addHalf(a[i], b[i])

proc halfAddPack(dst: var openArray[uint16], a, b: openArray[uint16]) {.noinline.} =
  var i = 0
  while i <= a.len - 16:
    dst.store(i, addHalf(U16x16.load(a, i), U16x16.load(b, i)))
    inc i, 16
  while i < a.len:
    dst[i] = addHalf(a[i], b[i])
    inc i

proc benchHalf(n, trials, rounds: int) =
  var hA = newSeq[uint16](n)
  var hB = newSeq[uint16](n)
  for i in 0 ..< n:
    # Finite positive/negative normals and subnormals (avoid NaN churn)
    let sign = uint16((i and 1) shl 15)
    hA[i] = sign or uint16(0x2000 + ((i * 37) mod 0x3800))
    hB[i] = uint16(0x2400 + ((i * 53) mod 0x3400))

  var expF = newSeq[float32](n)
  halfUnpackScalar(expF, hA)
  var expH = newSeq[uint16](n)
  halfPackScalar(expH, expF)
  var expAdd = newSeq[uint16](n)
  halfAddScalar(expAdd, hA, hB)

  var fDst = newSeq[float32](n)
  var hDst = newSeq[uint16](n)
  var s = newSeq[int64](trials)

  # fromHalfBits: scalar, pack, slice *Into
  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    for r in 0 ..< rounds:
      halfUnpackScalar(fDst, hA)
    let dt = ticks(getMonoTime()) - t0
    for i in 0 ..< n:
      must(f32Bits(fDst[i]) == f32Bits(expF[i]), "half unpack scalar")
    if t > 0:
      s[t - 1] = dt
  reportRow("half_fromBits_scalar", n * 2, n, rounds, s)

  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    for r in 0 ..< rounds:
      halfUnpackPack(fDst, hA)
    let dt = ticks(getMonoTime()) - t0
    for i in 0 ..< n:
      must(f32Bits(fDst[i]) == f32Bits(expF[i]), "half unpack pack")
    if t > 0:
      s[t - 1] = dt
  reportRow("half_fromBits_pack16", n * 2, n, rounds, s)

  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    for r in 0 ..< rounds:
      fromHalfBitsInto(fDst, hA)
    let dt = ticks(getMonoTime()) - t0
    for i in 0 ..< n:
      must(f32Bits(fDst[i]) == f32Bits(expF[i]), "half unpack slice")
    if t > 0:
      s[t - 1] = dt
  reportRow("half_fromBits_sliceInto", n * 2, n, rounds, s)

  # toHalfBits: scalar, pack, slice *Into
  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    for r in 0 ..< rounds:
      halfPackScalar(hDst, expF)
    let dt = ticks(getMonoTime()) - t0
    for i in 0 ..< n:
      must(hDst[i] == expH[i], "half pack scalar")
    if t > 0:
      s[t - 1] = dt
  reportRow("half_toBits_scalar", n * 4, n, rounds, s)

  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    for r in 0 ..< rounds:
      halfPackPack(hDst, expF)
    let dt = ticks(getMonoTime()) - t0
    for i in 0 ..< n:
      must(hDst[i] == expH[i], "half pack pack16")
    if t > 0:
      s[t - 1] = dt
  reportRow("half_toBits_pack16", n * 4, n, rounds, s)

  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    for r in 0 ..< rounds:
      toHalfBitsInto(hDst, expF)
    let dt = ticks(getMonoTime()) - t0
    for i in 0 ..< n:
      must(hDst[i] == expH[i], "half pack slice")
    if t > 0:
      s[t - 1] = dt
  reportRow("half_toBits_sliceInto", n * 4, n, rounds, s)

  # addHalf: scalar, pack, slice *Into
  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    for r in 0 ..< rounds:
      halfAddScalar(hDst, hA, hB)
    let dt = ticks(getMonoTime()) - t0
    for i in 0 ..< n:
      must(sameHalf(hDst[i], expAdd[i]), "half add scalar")
    if t > 0:
      s[t - 1] = dt
  reportRow("half_add_scalar", n * 4, n, rounds, s)

  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    for r in 0 ..< rounds:
      halfAddPack(hDst, hA, hB)
    let dt = ticks(getMonoTime()) - t0
    for i in 0 ..< n:
      must(sameHalf(hDst[i], expAdd[i]), "half add pack16")
    if t > 0:
      s[t - 1] = dt
  reportRow("half_add_pack16", n * 4, n, rounds, s)

  for t in 0 .. trials:
    let t0 = ticks(getMonoTime())
    for r in 0 ..< rounds:
      addHalfInto(hDst, hA, hB)
    let dt = ticks(getMonoTime()) - t0
    for i in 0 ..< n:
      must(sameHalf(hDst[i], expAdd[i]), "half add slice")
    if t > 0:
      s[t - 1] = dt
  reportRow("half_add_sliceInto", n * 4, n, rounds, s)

proc main() =
  var smoke = false
  for i in 1 .. paramCount():
    if paramStr(i) == "--smoke":
      smoke = true
  let trials = if smoke: 3 else: 9
  let rounds = if smoke: 4 else: 32
  let halfElems = if smoke: 2053 else: 16389

  echo "bench,bytes,elems,ns_per_pass,iqr_ns,ns_per_elem,gb_per_s"
  let blocks16 = if smoke: 128 else: 1024
  let blocks32 = if smoke: 64 else: 512
  let blocks64 = if smoke: 32 else: 256
  for keepProb in [240, 128, 16]:
    benchCompressWidth[16](
      "compress_u8x16_p" & $keepProb, blocks16, keepProb, trials, rounds
    )
    benchCompressWidth[32](
      "compress_u8x32_p" & $keepProb, blocks32, keepProb, trials, rounds
    )
    benchCompressWidth[64](
      "compress_u8x64_p" & $keepProb, blocks64, keepProb, trials, rounds
    )

  benchHalf(halfElems, trials, rounds)
  echo "v2_compress_half bench ok (smoke=",
    smoke, " halfConv=", hasHalfConversions(), " halfArith=", hasHalfArithmetic(), ")"

main()
