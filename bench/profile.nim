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

func trialOrders(seed: var uint32): array[10, array[3, int]] =
  # One warm-up, then all six permutations and one extra balanced cycle.
  # Shuffle trials, not individual slots: each kernel is first/middle/last
  # exactly three times, independently of the generator's low-bit period.
  let permutations = [[0, 1, 2], [1, 2, 0], [2, 0, 1],
                      [0, 2, 1], [2, 1, 0], [1, 0, 2]]
  result = default(array[10, array[3, int]])
  result[0] = permutations[int((randomStep(seed) shr 16) mod 6)]
  for i in 0 ..< 6: result[1+i] = permutations[i]
  let start = 3 * int(randomStep(seed) shr 31)
  for i in 0 ..< 3: result[7+i] = permutations[start+i]
  for i in 1 ..< 9:
    let j = i + int((randomStep(seed) shr 16) mod uint32(10-i))
    let tmp = result[i]
    result[i] = result[j]
    result[j] = tmp
  # Check the schedule outside the timer, excluding the warm-up.
  for slot in 0 ..< 3:
    var counts = [0, 0, 0]
    for i in 1 .. 9: inc counts[result[i][slot]]
    for count in counts:
      if count != 3: failedAssertImpl("unbalanced profile schedule")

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

proc verifyScans(xs: openArray[byte]) =
  # An error can alter the next key and then cancel in a chain checksum.
  for i in 0 ..< 16:
    let key = byte(i)
    let expected = scalar(xs, key)
    if single(xs, key) != expected: failedAssertImpl("profile single count mismatch")
    if four(xs, key) != expected: failedAssertImpl("profile four count mismatch")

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
  let orders = trialOrders(seed)
  for trial, order in orders:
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

func filterRow(data: var openArray[byte]; base, n, id: int): int {.inline.} =
  var view = data.toOpenArray(base, base+n-1)
  case id
  of 0: removeScalar(view)
  of 1: view.removeByte(0'u8)
  else: view.removeByte(U8x64, 0'u8)

proc measureFilter(xs: openArray[byte]; offset: int; seed: var uint32) =
  # Prepare independent rows before timing; the benchmark never times copying
  # the input back, nor re-filters an already compacted prefix.
  let rows = max(1, 32768 div xs.len)
  var data = newSeq[byte](rows * xs.len + offset)
  var expected = newSeq[byte](xs.len)
  for i in 0 ..< xs.len: expected[i] = xs[i]
  let keep = removeScalar(expected)
  # Counts from adjacent alignments can cancel in the timed sum. Exercise
  # the same rows and implementations individually outside the timer.
  for id in 0 .. 2:
    for row in 0 ..< rows:
      let base = offset + row * xs.len
      for i in 0 ..< xs.len: data[base+i] = xs[i]
      if filterRow(data, base, xs.len, id) != keep:
        failedAssertImpl("profile filter row count mismatch")
  var samples = default(array[3, Samples])
  let orders = trialOrders(seed)
  for trial, order in orders:
    for id in order:
      for row in 0 ..< rows:
        let base = offset + row * xs.len
        for i in 0 ..< xs.len: data[base+i] = xs[i]
      let start = ticks(getMonoTime())
      var total = 0
      for row in 0 ..< rows:
        let base = offset + row * xs.len
        inc total, filterRow(data, base, xs.len, id)
      let elapsed = ticks(getMonoTime()) - start
      if total != rows * keep: failedAssertImpl("profile filter count mismatch")
      for row in 0 ..< rows:
        let base = offset + row * xs.len
        for i in 0 ..< keep:
          if data[base+i] != expected[i]: failedAssertImpl("profile filter prefix mismatch")
      if trial != 0: samples[id][trial-1] = float64(elapsed) / float64(rows)
  report("filter", "loop", xs.len, offset, rows, samples[0])
  report("filter", "default", xs.len, offset, rows, samples[1])
  report("filter", "pack64", xs.len, offset, rows, samples[2])

func makeInput(n, shift: int): seq[byte] =
  # The logical input depends on n alone. Padding and trial scheduling do
  # not consume any draws from its generator, even in the --full sweep.
  var seed = 13483449'u32 xor uint32(n)
  result = newSeq[byte](n + shift)
  for i in 0 ..< n: result[shift+i] = byte(randomStep(seed) shr 28)

proc measure(n, shift: int) =
  var orderSeed = 0x9e3779b9'u32 xor uint32(n)
  let data = makeInput(n, shift)
  let xs = data.toOpenArray(shift, shift+n-1)
  verifyScans(xs)
  let rounds = 4 * max(1, 65536 div n)
  measureScan(xs, shift, rounds, 1, orderSeed)
  measureScan(xs, shift, rounds, 4, orderSeed)
  measureFilter(xs, shift, orderSeed)

echo "workload,variant,bytes,offset,passes,median_ns,iqr_ns"
when defined(profileSmoke):
  let aligned = makeInput(65, 0)
  for shift in [1, 7]:
    let shifted = makeInput(65, shift)
    for i in 0 ..< aligned.len:
      if aligned[i] != shifted[shift+i]: failedAssertImpl("profile inputs differ by offset")
  measure(65, 1)
else:
  for offset in [0, 1, 7]:
    for n in [15, 16, 17, 31, 32, 33, 63, 64, 65, 4096, 16384, 262144]:
      measure(n, offset)
    when defined(profileFull):
      measure(4194304, offset)
      measure(67108864, offset)
