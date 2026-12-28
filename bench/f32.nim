## §10.3 float32 benchmark: natural `for` loops vs `simdfony/f32`
## (`axpy`, `axpyWith`, `dotFast`, `dotFastWith`, `dotOrdered`, `dotWide`).
##
## Features:
## - Deterministic fixed-seed dyadic inputs generated before timing.
## - Exact multiples & tail lengths: 0, 1, 15, 16, 17, 31, 32, 33, 63, 64, 65, 257, 1024, 4096, 65536.
## - Alternating variant order per trial (1 warmup + 9 measured trials; --smoke: 1 + 3).
## - Verifies EVERY output element and guard sentinels on both sides outside the timer.
## - Emits CSV: op,variant,len,rounds,ns_per_call,iqr_ns,gb_per_s
##
## Usage:
##   v2_f32 [--smoke]
import std/[assertions, cmdline, monotimes, syncio]
import simdfony/[execution, f32]

const
  Seed = 0x20261225_F32B34C1'u64
  GuardPad = 16
  SentinelVal = -9876.5'f32
  AlphaVal = 0.5'f32
  Lengths = [0, 1, 15, 16, 17, 31, 32, 33, 63, 64, 65, 257, 1024, 4096, 65536]

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

proc nextRng(state: var uint64): uint64 {.inline.} =
  state = state * 6364136223846793005'u64 + 1442695040888963407'u64
  state

# Parameterized fill avoids PIN e5cbbd77 Shoggoth float32-literal splat bug in setup.
proc fillF32(dst: var openArray[float32], val: float32) {.noinline.} =
  for i in 0 ..< dst.len:
    dst[i] = val

proc copyF32(dst: var openArray[float32], src: openArray[float32]) {.noinline.} =
  for i in 0 ..< dst.len:
    dst[i] = src[i]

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

proc reportRow(
    op, variant: string, n, rounds, bytesPerCall: int, samples: var seq[int64]
) =
  let (medTotal, iqrTotal) = summarize(samples)
  let nsPerCall = medTotal / float64(rounds)
  let iqrNs = iqrTotal / float64(rounds)
  let gbps =
    if nsPerCall > 0.0 and bytesPerCall > 0:
      float64(bytesPerCall) / nsPerCall
    else:
      0.0
  echo op, ",", variant, ",", n, ",", rounds, ",", nsPerCall, ",", iqrNs, ",", gbps

# --- Natural `for` loop controls (all noinline for fair apples-to-apples call boundary) ---

func plainAxpy(
    y: var openArray[float32], x: openArray[float32], a: float32
) {.noinline.} =
  for i in 0 ..< y.len:
    y[i] = y[i] + a * x[i]

func plainDot(x, y: openArray[float32]): float32 {.noinline.} =
  var s = 0.0'f32
  for i in 0 ..< x.len:
    s = s + x[i] * y[i]
  s

func plainDotWide(x, y: openArray[float32]): float64 {.noinline.} =
  var s = 0.0'f64
  for i in 0 ..< x.len:
    s = s + float64(x[i]) * float64(y[i])
  s

# Non-inlined call wrappers prevent LICM from hoisting read-only dot calls out of the timed loop.
func callAxpyAuto(
    y: var openArray[float32], x: openArray[float32], a: float32
) {.noinline.} =
  axpy(y, x, a)

func callAxpyMax128(
    y: var openArray[float32], x: openArray[float32], a: float32
) {.noinline.} =
  axpyWith(max128, y, x, a)

func callAxpyRef(
    y: var openArray[float32], x: openArray[float32], a: float32
) {.noinline.} =
  axpyWith(reference, y, x, a)

func callDotFast(x, y: openArray[float32]): float32 {.noinline.} =
  dotFast(x, y)

func callDotMax128(x, y: openArray[float32]): float32 {.noinline.} =
  dotFastWith(max128, x, y)

func callDotRef(x, y: openArray[float32]): float32 {.noinline.} =
  dotFastWith(reference, x, y)

func callDotOrdered(x, y: openArray[float32]): float32 {.noinline.} =
  dotOrdered(x, y)

func callDotWide(x, y: openArray[float32]): float64 {.noinline.} =
  dotWide(x, y)

proc roundsFor(n: int, smoke: bool): int =
  let targetElems = if smoke: 262_144 else: 2_097_152
  let minRounds = if smoke: 4 else: 16
  let maxRounds = if smoke: 4096 else: 16384
  let r = targetElems div max(1, n)
  if r < minRounds:
    minRounds
  elif r > maxRounds:
    maxRounds
  else:
    r

proc verifyAxpyResult(
    yBuf, yInit, xBuf: openArray[float32], n, rounds: int, label: string
) =
  for i in 0 ..< GuardPad:
    must(yBuf[i] == SentinelVal, label & ": left guard corrupted")
  let mult = float32(rounds) * AlphaVal
  for i in 0 ..< n:
    let expected = yInit[GuardPad + i] + mult * xBuf[GuardPad + i]
    must(yBuf[GuardPad + i] == expected, label & ": element mismatch at " & $i)
  for i in GuardPad + n ..< GuardPad + n + GuardPad:
    must(yBuf[i] == SentinelVal, label & ": right guard corrupted")

proc benchAxpyLen(n, trials: int, smoke: bool, xBuf, yInit, yWork: var seq[float32]) =
  const variants = ["plain_for", "axpy_auto", "axpy_max128", "axpy_reference"]
  let rounds = roundsFor(n, smoke)
  var samples = newSeq[seq[int64]](variants.len)
  for v in 0 ..< variants.len:
    samples[v] = newSeq[int64](0)

  let lo = GuardPad
  let hi = GuardPad + n - 1
  let xs = xBuf.toOpenArray(lo, hi)

  for trial in 0 .. trials: # trial 0 is warmup
    for step in 0 ..< variants.len:
      let vid = (trial + step) mod variants.len
      copyF32(
        yWork.toOpenArray(0, GuardPad + n + GuardPad - 1),
        yInit.toOpenArray(0, GuardPad + n + GuardPad - 1),
      )

      let t0 = ticks(getMonoTime())
      case vid
      of 0:
        for r in 0 ..< rounds:
          plainAxpy(yWork.toOpenArray(lo, hi), xs, AlphaVal)
      of 1:
        for r in 0 ..< rounds:
          callAxpyAuto(yWork.toOpenArray(lo, hi), xs, AlphaVal)
      of 2:
        for r in 0 ..< rounds:
          callAxpyMax128(yWork.toOpenArray(lo, hi), xs, AlphaVal)
      else:
        for r in 0 ..< rounds:
          callAxpyRef(yWork.toOpenArray(lo, hi), xs, AlphaVal)
      let elapsed = ticks(getMonoTime()) - t0

      verifyAxpyResult(yWork, yInit, xBuf, n, rounds, variants[vid])
      if trial > 0:
        samples[vid].add elapsed

  # axpy traffic: read x (4B) + read y (4B) + write y (4B) = 12 bytes/element
  let bytesPerCall = n * 12
  for v in 0 ..< variants.len:
    reportRow("axpy", variants[v], n, rounds, bytesPerCall, samples[v])

proc benchDotLen(n, trials: int, smoke: bool, xBuf, yInit: openArray[float32]) =
  const variants = [
    "plain_for", "dotFast_auto", "dotFast_max128", "dotFast_reference", "dotOrdered",
    "plain_wide", "dotWide",
  ]
  let rounds = roundsFor(n, smoke)
  var samples = newSeq[seq[int64]](variants.len)
  for v in 0 ..< variants.len:
    samples[v] = newSeq[int64](0)

  let lo = GuardPad
  let hi = GuardPad + n - 1
  let xs = xBuf.toOpenArray(lo, hi)
  let ys = yInit.toOpenArray(lo, hi)

  # Exact expected dot product on our small dyadic data
  var expected = 0.0'f64
  for i in 0 ..< n:
    expected = expected + float64(xBuf[lo + i]) * float64(yInit[lo + i])
  let expectedTotal = float64(rounds) * expected

  for trial in 0 .. trials: # trial 0 is warmup
    for step in 0 ..< variants.len:
      let vid = (trial + step) mod variants.len
      var total = 0.0'f64

      let t0 = ticks(getMonoTime())
      case vid
      of 0:
        for r in 0 ..< rounds:
          total = total + float64(plainDot(xs, ys))
      of 1:
        for r in 0 ..< rounds:
          total = total + float64(callDotFast(xs, ys))
      of 2:
        for r in 0 ..< rounds:
          total = total + float64(callDotMax128(xs, ys))
      of 3:
        for r in 0 ..< rounds:
          total = total + float64(callDotRef(xs, ys))
      of 4:
        for r in 0 ..< rounds:
          total = total + float64(callDotOrdered(xs, ys))
      of 5:
        for r in 0 ..< rounds:
          total = total + plainDotWide(xs, ys)
      else:
        for r in 0 ..< rounds:
          total = total + callDotWide(xs, ys)
      let elapsed = ticks(getMonoTime()) - t0

      must(
        total == expectedTotal,
        variants[vid] & ": dot mismatch at n=" & $n & " got=" & $total & " want=" &
          $expectedTotal,
      )
      # Verify guard sentinels remain untouched
      for i in 0 ..< GuardPad:
        must(
          xBuf[i] == SentinelVal and yInit[i] == SentinelVal,
          variants[vid] & ": left sentinel",
        )
      for i in lo + n ..< lo + n + GuardPad:
        must(
          xBuf[i] == SentinelVal and yInit[i] == SentinelVal,
          variants[vid] & ": right sentinel",
        )
      if trial > 0:
        samples[vid].add elapsed

  # dot traffic: read x (4B) + read y (4B) = 8 bytes/element
  let bytesPerCall = n * 8
  for v in 0 ..< variants.len:
    reportRow("dot", variants[v], n, rounds, bytesPerCall, samples[v])

proc main() =
  var smoke = false
  for i in 1 .. paramCount():
    if paramStr(i) == "--smoke":
      smoke = true
  let trials = if smoke: 3 else: 9
  const maxN = 65536
  let cap = maxN + 2 * GuardPad

  var xBuf = newSeq[float32](cap)
  var yInit = newSeq[float32](cap)
  var yWork = newSeq[float32](cap)
  fillF32(xBuf, SentinelVal)
  fillF32(yInit, SentinelVal)
  fillF32(yWork, SentinelVal)

  # Fill active area with deterministic small dyadic values (multiples of 0.5 in [-1.5, 1.5])
  var rng = Seed
  for i in 0 ..< maxN:
    let a = int(nextRng(rng) and 7'u64) - 3 # -3..4 -> clamp to -3..3
    let ax = if a > 3: 3 else: a
    let b = int(nextRng(rng) and 7'u64) - 3
    let by = if b > 3: 3 else: b
    xBuf[GuardPad + i] = float32(ax) * 0.5'f32
    yInit[GuardPad + i] = float32(by) * 0.5'f32

  echo "op,variant,len,rounds,ns_per_call,iqr_ns,gb_per_s"
  for idx in 0 ..< Lengths.len:
    let n = Lengths[idx]
    # Set right guard sentinels immediately after active length n
    fillF32(xBuf.toOpenArray(GuardPad + n, GuardPad + n + GuardPad - 1), SentinelVal)
    fillF32(yInit.toOpenArray(GuardPad + n, GuardPad + n + GuardPad - 1), SentinelVal)
    benchAxpyLen(n, trials, smoke, xBuf, yInit, yWork)
    benchDotLen(n, trials, smoke, xBuf, yInit)
    # Restore overwritten elements in [GuardPad+n ..< GuardPad+n+GuardPad] for longer runs
    if idx + 1 < Lengths.len:
      var rngRestore = Seed
      for i in 0 ..< n + GuardPad:
        let a = int(nextRng(rngRestore) and 7'u64) - 3
        let ax = if a > 3: 3 else: a
        let b = int(nextRng(rngRestore) and 7'u64) - 3
        let by = if b > 3: 3 else: b
        if i >= n and i < maxN:
          xBuf[GuardPad + i] = float32(ax) * 0.5'f32
          yInit[GuardPad + i] = float32(by) * 0.5'f32

main()
