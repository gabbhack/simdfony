## Reproducible, paired host measurements. No timing threshold in CI.
import simdfony, std/[assertions, syncio, monotimes]

type Samples = array[9, float64]

proc report(operation, variant: string; n, offset, rounds: int; samples: var Samples) =
  for i in 1 ..< samples.len:
    let x = samples[i]
    var j = i
    while j > 0 and samples[j-1] > x:
      samples[j] = samples[j-1]
      dec j
    samples[j] = x
  echo operation, ",", variant, ",", n, ",", offset, ",", rounds, ",", samples[4], ",", samples[6] - samples[2]

func randomStep(seed: var uint32): uint32 =
  seed = seed * 1664525'u32 + 1013904223'u32
  seed

func scalar(xs: openArray[byte]; key: byte): int {.noinline.} =
  result = 0
  for x in xs:
    if x == key: inc result

func single(xs: openArray[byte]; key: byte): int {.noinline.} =
  let needle = U8x16.splat(key)
  simdCountIf(U8x16, xs, x): x.eq(needle)

func four(xs: openArray[byte]; key: byte): int {.noinline.} =
  let k = U8x16.splat(key)
  var i, a, b, c, d = 0
  while i <= xs.len - 64:
    inc a, U8x16.load(xs, i).eq(k).countTrue
    inc b, U8x16.load(xs, i+16).eq(k).countTrue
    inc c, U8x16.load(xs, i+32).eq(k).countTrue
    inc d, U8x16.load(xs, i+48).eq(k).countTrue
    inc i, 64
  result = a + b + c + d
  while i < xs.len:
    if xs[i] == key: inc result
    inc i

# Dependent passes vs four independent streams. Change keys every pass;
# return a checksum of the whole run, not just the final sample.
template scan(xs, rounds, chains, kernel: untyped): untyped {.untyped.} =
  block:
    var sums = [0, 1, 2, 3]
    for i in 0 ..< rounds:
      let slot = i mod chains
      let key = byte((i + sums[slot]) and 15)
      inc sums[slot], kernel(xs, key)
    sums

proc measureScan(xs: openArray[byte]; offset, rounds, chains: int; seed: var uint32) =
  var samples = default(array[3, Samples])
  let expected = scan(xs, rounds, chains, scalar)
  for trial in 0 .. 9: # first is warm-up
    var order = [0, 1, 2]
    for i in 0 ..< 2:
      let j = i + int(randomStep(seed) mod uint32(3-i))
      let tmp = order[i]
      order[i] = order[j]
      order[j] = tmp
    for id in order:
      let start = ticks(getMonoTime())
      let actual = case id
        of 0: scan(xs, rounds, chains, scalar)
        of 1: scan(xs, rounds, chains, single)
        else: scan(xs, rounds, chains, four)
      let elapsed = ticks(getMonoTime()) - start
      for i in 0 ..< 4:
        if actual[i] != expected[i]: failedAssertImpl("profile scan checksum mismatch")
      if trial != 0: samples[id][trial-1] = float64(elapsed) / float64(rounds)
  let mode = if chains == 1: "dependent" else: "independent"
  report(mode, "loop", xs.len, offset, rounds, samples[0])
  report(mode, "pack16", xs.len, offset, rounds, samples[1])
  report(mode, "pack16x4", xs.len, offset, rounds, samples[2])

func removeScalar(xs: var openArray[byte]): int {.noinline.} =
  result = 0
  for i in 0 ..< xs.len:
    if xs[i] != 0:
      xs[result] = xs[i]
      inc result

proc measureFilter(xs: openArray[byte]; offset: int; seed: var uint32) =
  # Prepare independent rows before timing; the benchmark never times copying
  # the input back, nor re-filters an already compacted prefix.
  let rows = max(1, 32768 div xs.len)
  var data = newSeq[byte](rows * xs.len + offset)
  var expected = newSeq[byte](xs.len)
  for i in 0 ..< xs.len: expected[i] = xs[i]
  let keep = removeScalar(expected)
  var samples = default(array[2, Samples])
  for trial in 0 .. 9:
    let first = int(randomStep(seed) shr 31)
    for turn in 0 .. 1:
      let id = first xor turn
      for row in 0 ..< rows:
        let base = offset + row * xs.len
        for i in 0 ..< xs.len: data[base+i] = xs[i]
      let start = ticks(getMonoTime())
      var total = 0
      for row in 0 ..< rows:
        let base = offset + row * xs.len
        var view = data.toOpenArray(base, base+xs.len-1)
        if id == 0: inc total, removeScalar(view)
        else: inc total, view.removeByte(U8x64, 0'u8)
      let elapsed = ticks(getMonoTime()) - start
      if total != rows * keep: failedAssertImpl("profile filter count mismatch")
      for row in 0 ..< rows:
        let base = offset + row * xs.len
        for i in 0 ..< keep:
          if data[base+i] != expected[i]: failedAssertImpl("profile filter prefix mismatch")
      if trial != 0: samples[id][trial-1] = float64(elapsed) / float64(rows)
  report("filter", "loop", xs.len, offset, rows, samples[0])
  report("filter", "pack64", xs.len, offset, rows, samples[1])

proc measure(n, shift: int; seed: var uint32) =
  var data = newSeq[byte](n + shift)
  for i in 0 ..< data.len: data[i] = byte(randomStep(seed) shr 28)
  let xs = data.toOpenArray(shift, shift+n-1)
  let rounds = 4 * max(1, 65536 div n)
  measureScan(xs, shift, rounds, 1, seed)
  measureScan(xs, shift, rounds, 4, seed)
  measureFilter(xs, shift, seed)

echo "workload,variant,bytes,offset,passes,median_ns,iqr_ns"
var seed = 13483449'u32
when defined(profileSmoke):
  measure(65, 1, seed)
else:
  for offset in [0, 1, 7]:
    for n in [15, 16, 17, 31, 32, 33, 63, 64, 65, 16384, 262144]:
      measure(n, offset, seed)
    when defined(profileFull):
      measure(4194304, offset, seed)
      measure(67108864, offset, seed)
