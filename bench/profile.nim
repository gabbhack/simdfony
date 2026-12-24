## Reproducible, paired host measurements. No timing threshold in CI.
import simdfony, std/[assertions, syncio, monotimes]

include active
when defined(profileDirect):
  {.compile: "reference.c".}
  func available(): cint {.importc: "sf_can_reference".}
  func directRegister(p: ptr byte; n: csize_t): csize_t {.importc: "sf_direct_register".}
  func manual(p: ptr byte; n: csize_t): csize_t {.importc: "sf_reference".}

include trials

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

    if activeMask(xs, key) != expected or activeCount(xs, key) != expected or
        activeSplit(xs, key) != expected: failedAssertImpl("profile active count mismatch")

# 0 = serial calls with predetermined keys, 1 or 4 = feedback chains.
# Only four() uses independent accumulators *inside* the same pass.
template scan(xs, rounds, chains, kernel: untyped): untyped {.untyped.} =
  block:
    var sums = [0, 1, 2, 3]
    for i in 0 ..< rounds:
      let slot = if chains == 1: 0 else: i and 3
      let key = if chains == 0: byte(i and 15) else: byte((i + sums[slot]) and 15)
      inc sums[slot], kernel(xs, key)
    sums

template measureScan(xs, offset, rounds, chains, seed, mode, a, b, c, nameA, nameB, nameC: untyped) {.untyped.} =
  block:
    var samples = default(array[3, Samples])
    let expected = scan(xs, rounds, chains, scalar)
    let orders = trialOrders(seed)
    for trial, order in orders:
      for id in order:
        let start = ticks(getMonoTime())
        let actual = case id
          of 0: scan(xs, rounds, chains, a)
          of 1: scan(xs, rounds, chains, b)
          else: scan(xs, rounds, chains, c)
        let elapsed = ticks(getMonoTime()) - start
        for i in 0 ..< 4:
          if actual[i] != expected[i]: failedAssertImpl("profile scan checksum mismatch")
        if trial != 0: samples[id][trial-1] = float64(elapsed) / float64(rounds)
    report(mode, nameA, xs.len, offset, rounds, samples[0])
    report(mode, nameB, xs.len, offset, rounds, samples[1])
    report(mode, nameC, xs.len, offset, rounds, samples[2])

func removeScalar(xs: var openArray[byte]): int {.noinline.} =
  result = 0
  for i in 0 ..< xs.len:
    if xs[i] != 0:
      xs[result] = xs[i]
      inc result

when defined(profilePredicates):
  import simdfony/experimental

  func exclude(data: var openArray[byte]; key: byte): int {.simdFilter.} =
    for x in data: keep x != key

  func upper(data: var openArray[byte]; key: byte): int {.simdFilter.} =
    for x in data: keep x >= key

  func upperScalar(xs: var openArray[byte]): int {.noinline.} =
    result = 0
    for i in 0 ..< xs.len:
      if xs[i] >= 128:
        xs[result] = xs[i]
        inc result

func filterRow[ordered: static[bool]](data: var openArray[byte]; base, n, id: int): int {.inline.} =
  var view = data.toOpenArray(base, base+n-1)
  when defined(profilePredicates):
    when ordered:
      case id
      of 0: upperScalar(view)
      of 1: upper(view, 128'u8)
      else: simdKeepIf(U8x64, view, v): v.ge(U8x64.splat(128'u8))
    else:
      case id
      of 0: exclude(view, 0'u8)
      of 1: view.removeByte(0'u8)
      else: simdKeepIf(U8x64, view, v): v.ne(U8x64.zero)
  else:
    case id
    of 0:
      when defined(profileDirect):
        int(directRegister(addr view[0], csize_t(n)))
      else: removeScalar(view)
    of 1: view.removeByte(0'u8)
    else:
      when defined(profileDirect): int(manual(addr view[0], csize_t(n)))
      else: simdKeepIf(U8x64, view, v): v.ne(U8x64.zero)

proc measureFilter[ordered: static[bool]](xs: openArray[byte]; offset: int; seed: var uint32; label: string) =
  # Prepare independent rows before timing; the benchmark never times copying
  # the input back, nor re-filters an already compacted prefix.
  let rows = max(1, 32768 div xs.len)
  var data = newSeq[byte](rows * xs.len + offset)
  var expected = newSeq[byte](xs.len)
  # Build a separate prefix, without calling any of the timed functions.
  var keep = 0
  for v in xs:
    if (if ordered: v >= 128 else: v != 0):
      expected[keep] = v
      inc keep
  # Counts from adjacent alignments can cancel in the timed sum. Exercise
  # the same rows and implementations individually outside the timer.
  for id in 0 .. 2:
    for row in 0 ..< rows:
      let base = offset + row * xs.len
      for i in 0 ..< xs.len: data[base+i] = xs[i]
      if filterRow[ordered](data, base, xs.len, id) != keep:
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
        inc total, filterRow[ordered](data, base, xs.len, id)
      let elapsed = ticks(getMonoTime()) - start
      if total != rows * keep: failedAssertImpl("profile filter count mismatch")
      for row in 0 ..< rows:
        let base = offset + row * xs.len
        for i in 0 ..< keep:
          if data[base+i] != expected[i]: failedAssertImpl("profile filter prefix mismatch")
      if trial != 0: samples[id][trial-1] = float64(elapsed) / float64(rows)
  when defined(profileDirect):
    report(label, "register", xs.len, offset, rows, samples[0])
    report(label, "intrinsics", xs.len, offset, rows, samples[2])
  else:
    when defined(profilePredicates) and not ordered:
      report(label, "generated", xs.len, offset, rows, samples[0])
    else:
      report(label, "loop", xs.len, offset, rows, samples[0])
    report(label, "keep64", xs.len, offset, rows, samples[2])
  when ordered: report(label, "generated", xs.len, offset, rows, samples[1])
  else: report(label, "default", xs.len, offset, rows, samples[1])

func makeInput(n, shift: int): seq[byte] =
  # The logical input depends on n alone. Padding and trial scheduling do
  # not consume any draws from its generator, even in the --full sweep.
  var seed = 13483449'u32 xor uint32(n)
  result = newSeq[byte](n + shift)
  for i in 0 ..< n: result[shift+i] = byte(randomStep(seed) shr 28)

proc measure(n, shift: int) =
  var orderSeed = 0x9e3779b9'u32 xor uint32(n)
  when not defined(profilePredicates):
    let data = makeInput(n, shift)
    let xs = data.toOpenArray(shift, shift+n-1)
    when not (defined(profileDirect) or defined(profileDensity)):
      verifyScans(xs)
      # Even at 64 MiB, each chain consumes at least one previous result.
      let rounds = 4 * max(2, 65536 div n)
      for chains in [1, 4, 0]:
        let mode = if chains == 1: "dependent" elif chains == 4: "feedback4" else: "serial"
        measureScan(xs, shift, rounds, chains, orderSeed, mode,
          scalar, single, four, "loop", "pack16", "pack16x4")
      let serial = 0
      measureScan(xs, shift, rounds, serial, orderSeed, "active",
        activeMask, activeCount, activeSplit, "mask", "prefix", "split")
    measureFilter[false](xs, shift, orderSeed, "filter")
  when defined(profileDensity) or defined(profileDirect):
    # Correlated inputs: increasing the threshold never removes a previous match.
    for limit in [0, 1, 16, 128, 240, 256]:
      var state = 13483449'u32 xor uint32(n)
      var values = newSeq[byte](n)
      for i in 0 ..< n:
        let draw = randomStep(state)
        values[i] = if int(draw shr 24) < limit: 0'u8 else: byte(1 + ((draw shr 8) mod 255))
      measureFilter[false](values, shift, orderSeed, "drop" & $limit)
      when defined(profilePredicates):
        # Same keep bits, but vary all seven low bits on both sides of 128.
        state = 13483449'u32 xor uint32(n)
        for i in 0 ..< n:
          let draw = randomStep(state)
          let lo = byte((draw shr 8) and 127)
          values[i] = if int(draw shr 24) < limit: lo else: lo or 128'u8
        measureFilter[true](values, shift, orderSeed, "upperDrop" & $limit)

when defined(profileDirect):
  if available() == 0: quit("direct comparison requires usable AVX-512 VBMI2", 2)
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
