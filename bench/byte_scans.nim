## Measure byte scans at different offsets and lengths.
## Supports `--smoke` for fast CI verification (checks every result outside timer).
## Compares plain Nimony loop, `autoSelect`, `reference`, and direct fast path
## (`max128` / `max256` / `max512` on C; SWAR on native) across short hits in
## long buffers, K=5..8 runtime keys, and representative lengths.
import std/[assertions, cmdline, monotimes, syncio, volatile]
import simdfony/[execution, bytes]
import simdfony/private/facts

const benchSeed = 20261225'u64

func nextRng(s: var uint64): uint64 {.inline.} =
  s = s * 6364136223846793005'u64 + 1442695040888963407'u64
  s

func plainScanUntil(
    x: openArray[byte], first: int, a, b, below: byte
): ByteRun {.noinline.} =
  var i = first
  var nonAscii = false
  while i < x.len:
    let u = x[i]
    if u == a or u == b or u < below:
      return (stop: i, nonAscii: nonAscii)
    if u >= 128'u8:
      nonAscii = true
    inc i
  (stop: x.len, nonAscii: nonAscii)

func plainFindAny8(
    x: openArray[byte], first: int, keys: array[8, byte]
): int {.noinline.} =
  var i = first
  while i < x.len:
    let u = x[i]
    for j in 0 ..< 8:
      if u == keys[j]:
        return i
    inc i
  -1

func plainSkipWs(
    x: openArray[byte], first: int, keys: array[4, byte]
): int {.noinline.} =
  var i = first
  while i < x.len:
    let u = x[i]
    if u != keys[0] and u != keys[1] and u != keys[2] and u != keys[3]:
      return i
    inc i
  x.len

func plainSkipDigits(x: openArray[byte], first: int, lo, hi: byte): int {.noinline.} =
  var i = first
  while i < x.len:
    let u = x[i]
    if u < lo or u > hi:
      return i
    inc i
  x.len

func plainFindByte(x: openArray[byte], first: int, k: byte): int {.noinline.} =
  var i = first
  while i < x.len:
    if x[i] == k:
      return i
    inc i
  -1

func plainCountByte(x: openArray[byte], first: int, k: byte): int {.noinline.} =
  result = 0
  var i = first
  while i < x.len:
    if x[i] == k:
      inc result
    inc i

func plainIsAscii(x: openArray[byte], first: int): bool {.noinline.} =
  var i = first
  while i < x.len:
    if x[i] >= 128'u8:
      return false
    inc i
  true

proc sortF64(a: var openArray[float64]) =
  for i in 1 ..< a.len:
    let key = a[i]
    var j = i - 1
    while j >= 0 and a[j] > key:
      a[j + 1] = a[j]
      dec j
    a[j + 1] = key

proc median(a: openArray[float64]): float64 =
  let n = a.len
  if (n and 1) == 1:
    a[n div 2]
  else:
    0.5 * (a[n div 2 - 1] + a[n div 2])

proc iqr(a: openArray[float64]): float64 =
  let n = a.len
  let q1 = a[n div 4]
  let q3 = a[(3 * n) div 4]
  q3 - q1

proc makeBuffer(n, hitPos: int, fillByte, hitByte: byte, highPos: int = -1): seq[byte] =
  result = newSeq[byte](n)
  for i in 0 ..< n:
    result[i] = fillByte
  if highPos >= 0 and highPos < n:
    result[highPos] = 0xC3'u8
  if hitPos >= 0 and hitPos < n:
    result[hitPos] = hitByte

proc report(op, variant: string, bufLen, hitDist: int, samples: var seq[float64]) =
  sortF64(samples)
  let med = median(samples)
  let spread = iqr(samples)
  echo op, ",", variant, ",", bufLen, ",", hitDist, ",", med, ",", spread

proc benchScanUntil(bufLen, hitPos, highPos, trials, rounds: int, first = 0) =
  var buf =
    makeBuffer(bufLen + first, hitPos + first, 0x61'u8, 0x22'u8, highPos + first)
  let expected = plainScanUntil(buf, first, 0x22'u8, 0x5C'u8, 0x20'u8)
  var sink: int = 0
  const variants = ["plain", "autoSelect", "reference", "max128", "max256"]
  var allSamples = default(array[variants.len, seq[float64]])
  for v in 0 ..< variants.len:
    allSamples[v] = newSeq[float64](trials)

  for t in 0 .. trials: # trial 0 is warmup
    for step in 0 ..< variants.len:
      let v = (t + step) mod variants.len
      var acc = 0
      let t0 = ticks(getMonoTime())
      case v
      of 0:
        for r in 0 ..< rounds:
          let res = plainScanUntil(buf, first, 0x22'u8, 0x5C'u8, 0x20'u8)
          acc += res.stop + int(res.nonAscii)
      of 1:
        for r in 0 ..< rounds:
          let res = scanUntil2OrBelow(buf, first, 0x22'u8, 0x5C'u8, 0x20'u8)
          acc += res.stop + int(res.nonAscii)
      of 2:
        for r in 0 ..< rounds:
          let res =
            scanUntil2OrBelowWith(reference, buf, first, 0x22'u8, 0x5C'u8, 0x20'u8)
          acc += res.stop + int(res.nonAscii)
      of 3:
        for r in 0 ..< rounds:
          let res = scanUntil2OrBelowWith(max128, buf, first, 0x22'u8, 0x5C'u8, 0x20'u8)
          acc += res.stop + int(res.nonAscii)
      else:
        for r in 0 ..< rounds:
          let res = scanUntil2OrBelowWith(max256, buf, first, 0x22'u8, 0x5C'u8, 0x20'u8)
          acc += res.stop + int(res.nonAscii)
      let elapsed = ticks(getMonoTime()) - t0
      volatileStore(addr sink, acc)
      if acc != rounds * (expected.stop + int(expected.nonAscii)):
        failedAssertImpl("benchScanUntil result mismatch")
      if t > 0:
        allSamples[v][t - 1] = float64(elapsed) / float64(rounds)

  let op = if first == 0: "scanUntil2OrBelow" else: "scanUntil2OrBelow/first=1"
  for v in 0 ..< variants.len:
    report(op, variants[v], bufLen, hitPos, allSamples[v])

proc benchFindAny8Runtime(bufLen, hitPos, trials, rounds: int) =
  var rng = benchSeed
  var keySets = default(array[8, array[8, byte]])
  for s in 0 .. 7:
    for j in 0 .. 7:
      keySets[s][j] = byte(0x80 + ((s * 8 + j) mod 64))
    keySets[s][7] = byte(0x22 + s) # unique match target per runtime key set
  var bufs = default(array[8, seq[byte]])
  var expecteds = default(array[8, int])
  for s in 0 .. 7:
    bufs[s] = makeBuffer(bufLen, hitPos, 0x61'u8, byte(0x22 + s))
    expecteds[s] = plainFindAny8(bufs[s], 0, keySets[s])
    discard nextRng(rng)

  var sink: int = 0
  let variants = ["plain", "autoSelect", "reference", "max128"]
  var allSamples = default(array[4, seq[float64]])
  for v in 0 .. 3:
    allSamples[v] = newSeq[float64](trials)

  var expectedSum = 0
  for r in 0 ..< rounds:
    expectedSum += expecteds[r and 7]

  for t in 0 .. trials:
    for step in 0 .. 3:
      let v = (t + step) mod 4
      var acc = 0
      let t0 = ticks(getMonoTime())
      case v
      of 0:
        for r in 0 ..< rounds:
          let idx = r and 7
          acc += plainFindAny8(bufs[idx], 0, keySets[idx])
      of 1:
        for r in 0 ..< rounds:
          let idx = r and 7
          acc += findAnyByte(bufs[idx], 0, keySets[idx])
      of 2:
        for r in 0 ..< rounds:
          let idx = r and 7
          acc += findAnyByteWith(reference, bufs[idx], 0, keySets[idx])
      else:
        for r in 0 ..< rounds:
          let idx = r and 7
          acc += findAnyByteWith(max128, bufs[idx], 0, keySets[idx])
      let elapsed = ticks(getMonoTime()) - t0
      volatileStore(addr sink, acc)
      if acc != expectedSum:
        failedAssertImpl("benchFindAny8Runtime result mismatch")
      if t > 0:
        allSamples[v][t - 1] = float64(elapsed) / float64(rounds)

  for v in 0 .. 3:
    report("findAnyByte_K8_runtime", variants[v], bufLen, hitPos, allSamples[v])

proc benchSkipWsAndDigits(bufLen, stopPos, trials, rounds: int) =
  let wsKeys = [0x20'u8, 0x09, 0x0A, 0x0D]
  var wsBuf = newSeq[byte](bufLen)
  for i in 0 ..< bufLen:
    wsBuf[i] = wsKeys[i and 3]
  if stopPos < bufLen:
    wsBuf[stopPos] = 0x0B'u8
  let expWs = plainSkipWs(wsBuf, 0, wsKeys)

  var digBuf = newSeq[byte](bufLen)
  for i in 0 ..< bufLen:
    digBuf[i] = byte(0x30 + (i mod 10))
  if stopPos < bufLen:
    digBuf[stopPos] = 0x3A'u8
  let expDig = plainSkipDigits(digBuf, 0, 0x30'u8, 0x39'u8)

  var sink: int = 0
  let variants = ["plain", "autoSelect", "reference", "max128"]
  var wsSamples = default(array[4, seq[float64]])
  var digSamples = default(array[4, seq[float64]])
  for v in 0 .. 3:
    wsSamples[v] = newSeq[float64](trials)
    digSamples[v] = newSeq[float64](trials)

  for t in 0 .. trials:
    for v in 0 .. 3:
      var acc = 0
      let t0 = ticks(getMonoTime())
      case v
      of 0:
        for r in 0 ..< rounds:
          acc += plainSkipWs(wsBuf, 0, wsKeys)
      of 1:
        for r in 0 ..< rounds:
          acc += skipWhileIn(wsBuf, 0, wsKeys)
      of 2:
        for r in 0 ..< rounds:
          acc += skipWhileInWith(reference, wsBuf, 0, wsKeys)
      else:
        for r in 0 ..< rounds:
          acc += skipWhileInWith(max128, wsBuf, 0, wsKeys)
      let elapsed = ticks(getMonoTime()) - t0
      volatileStore(addr sink, acc)
      if acc != rounds * expWs:
        failedAssertImpl("skipWs mismatch")
      if t > 0:
        wsSamples[v][t - 1] = float64(elapsed) / float64(rounds)

      var acc2 = 0
      let t1 = ticks(getMonoTime())
      case v
      of 0:
        for r in 0 ..< rounds:
          acc2 += plainSkipDigits(digBuf, 0, 0x30'u8, 0x39'u8)
      of 1:
        for r in 0 ..< rounds:
          acc2 += skipWhileInRange(digBuf, 0, 0x30'u8, 0x39'u8)
      of 2:
        for r in 0 ..< rounds:
          acc2 += skipWhileInRangeWith(reference, digBuf, 0, 0x30'u8, 0x39'u8)
      else:
        for r in 0 ..< rounds:
          acc2 += skipWhileInRangeWith(max128, digBuf, 0, 0x30'u8, 0x39'u8)
      let elapsed2 = ticks(getMonoTime()) - t1
      volatileStore(addr sink, acc2)
      if acc2 != rounds * expDig:
        failedAssertImpl("skipDigits mismatch")
      if t > 0:
        digSamples[v][t - 1] = float64(elapsed2) / float64(rounds)

  for v in 0 .. 3:
    report("skipWhileIn_ws", variants[v], bufLen, stopPos, wsSamples[v])
  for v in 0 .. 3:
    report("skipWhileInRange_digits", variants[v], bufLen, stopPos, digSamples[v])

proc benchClassicOps(bufLen, hitPos, trials, rounds: int) =
  var buf = makeBuffer(bufLen, hitPos, 0x61'u8, 0x0A'u8)
  let expFind = plainFindByte(buf, 0, 0x0A'u8)
  let expCount = plainCountByte(buf, 0, 0x61'u8)
  let expAscii = plainIsAscii(buf, 0)
  var sink: int = 0
  let variants = ["plain", "autoSelect", "reference", "max128"]
  var fSamp = default(array[4, seq[float64]])
  var cSamp = default(array[4, seq[float64]])
  var aSamp = default(array[4, seq[float64]])
  for v in 0 .. 3:
    fSamp[v] = newSeq[float64](trials)
    cSamp[v] = newSeq[float64](trials)
    aSamp[v] = newSeq[float64](trials)

  for t in 0 .. trials:
    for v in 0 .. 3:
      var acc = 0
      let t0 = ticks(getMonoTime())
      case v
      of 0:
        for r in 0 ..< rounds:
          acc += plainFindByte(buf, 0, 0x0A'u8)
      of 1:
        for r in 0 ..< rounds:
          acc += findByte(buf, 0, 0x0A'u8)
      of 2:
        for r in 0 ..< rounds:
          acc += findByteWith(reference, buf, 0, 0x0A'u8)
      else:
        for r in 0 ..< rounds:
          acc += findByteWith(max128, buf, 0, 0x0A'u8)
      let e0 = ticks(getMonoTime()) - t0
      volatileStore(addr sink, acc)
      if acc != rounds * expFind:
        failedAssertImpl("findByte mismatch")
      if t > 0:
        fSamp[v][t - 1] = float64(e0) / float64(rounds)

      var accC = 0
      let t1 = ticks(getMonoTime())
      case v
      of 0:
        for r in 0 ..< rounds:
          accC += plainCountByte(buf, 0, 0x61'u8)
      of 1:
        for r in 0 ..< rounds:
          accC += countByte(buf, 0, 0x61'u8)
      of 2:
        for r in 0 ..< rounds:
          accC += countByteWith(reference, buf, 0, 0x61'u8)
      else:
        for r in 0 ..< rounds:
          accC += countByteWith(max128, buf, 0, 0x61'u8)
      let e1 = ticks(getMonoTime()) - t1
      volatileStore(addr sink, accC)
      if accC != rounds * expCount:
        failedAssertImpl("countByte mismatch")
      if t > 0:
        cSamp[v][t - 1] = float64(e1) / float64(rounds)

      var accA = 0
      let t2 = ticks(getMonoTime())
      case v
      of 0:
        for r in 0 ..< rounds:
          accA += int(plainIsAscii(buf, 0))
      of 1:
        for r in 0 ..< rounds:
          accA += int(isAscii(buf, 0))
      of 2:
        for r in 0 ..< rounds:
          accA += int(isAsciiWith(reference, buf, 0))
      else:
        for r in 0 ..< rounds:
          accA += int(isAsciiWith(max128, buf, 0))
      let e2 = ticks(getMonoTime()) - t2
      volatileStore(addr sink, accA)
      if accA != rounds * int(expAscii):
        failedAssertImpl("isAscii mismatch")
      if t > 0:
        aSamp[v][t - 1] = float64(e2) / float64(rounds)

  for v in 0 .. 3:
    report("findByte", variants[v], bufLen, hitPos, fSamp[v])
  for v in 0 .. 3:
    report("countByte", variants[v], bufLen, hitPos, cSamp[v])
  for v in 0 .. 3:
    report("isAscii", variants[v], bufLen, hitPos, aSamp[v])

proc main() =
  var smoke = false
  for i in 1 .. paramCount():
    if paramStr(i) == "--smoke":
      smoke = true
  let trials = if smoke: 3 else: 9
  let shortRounds = if smoke: 200 else: 4000
  let longRounds = if smoke: 50 else: 500
  let backend = if currentBackend == backendNative: "n" else: "c"
  echo "# seed=", benchSeed, " backend=", backend, " smoke=", smoke
  echo "op,variant,buf_len,hit_dist,median_ns,iqr_ns"

  # Short hit in a long buffer (2-byte JSON key in 8192-byte buffer, §10.4)
  benchScanUntil(8192, 2, -1, trials, shortRounds)
  benchScanUntil(8192, 15, 4, trials, shortRounds)
  benchScanUntil(8192, 64, 32, trials, longRounds)
  benchScanUntil(8192, 8191, 4000, trials, longRounds)
  benchScanUntil(33, 33, -1, trials, shortRounds)

  # Skip the opening quote. Lengths and hit distances are relative to first.
  for stop in [2, 10, 15, 16, 20, 128, 256, 8191]:
    benchScanUntil(8192, stop, -1, trials, shortRounds, first = 1)
  for n in [15, 16, 17, 47, 48, 49, 79, 80, 81, 143, 144, 145, 4096, 4097]:
    benchScanUntil(n, n, n div 2, trials, longRounds, first = 1)

  # K=5..8 runtime keys varying across calls (§10.4)
  benchFindAny8Runtime(8192, 2, trials, shortRounds)
  benchFindAny8Runtime(8192, 256, trials, longRounds)
  benchFindAny8Runtime(8192, 8192, trials, longRounds)

  # Whitespace and digits skipping
  benchSkipWsAndDigits(8192, 3, trials, shortRounds)
  benchSkipWsAndDigits(8192, 65, trials, longRounds)

  # Classic T4b byte ops (findByte, countByte, isAscii)
  benchClassicOps(17, 16, trials, shortRounds)
  benchClassicOps(256, 255, trials, longRounds)
  benchClassicOps(8192, 8191, trials, longRounds)

main()
