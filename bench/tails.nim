## Exhaust the remainders without changing the width selector. The arithmetic
## receives only the inputs it needs, so the wrapper pays for 1, 2 or 3 checks.
import simdfony/loops, simdfony/private/[facts, validation]
import std/[assertions, monotimes, syncio, volatile]
include trials

const
  requestedPlanName =
    when flagLoopScalar:
      "scalarLoop"
    elif flagLoopArray:
      "arrayLoop"
    elif flagLoopFixed:
      "fixedLoop"
    elif flagLoopScalable:
      "scalableLoop"
    else:
      "automatic"
  usePaddedTail = flagPaddedTail

func copyLoop(d: var openArray[float32], a: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< d.len:
    d[i] = a[i]
func addLoop(d: var openArray[float32], a, b: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< d.len:
    d[i] = a[i] + b[i]
func scaleLoop(
    d: var openArray[float32], a: openArray[float32], k: float32
) {.simdLoop.} =
  for i in 0 ..< d.len:
    d[i] = a[i] * k
func blendLoop(
    d: var openArray[float32], a, b: openArray[float32], k: float32
) {.simdLoop.} =
  for i in 0 ..< d.len:
    d[i] = a[i] * k + b[i]
func productLoop(d: var openArray[float32], a, b, c: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< d.len:
    d[i] = a[i] * b[i] + c[i]
func ratioLoop(d: var openArray[float32], a, b, c: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< d.len:
    d[i] = (a[i] + b[i]) / c[i]
func updateLoop(
    d: var openArray[float32], a: openArray[float32], k: float32
) {.simdLoop.} =
  for i in 0 ..< d.len:
    d[i] = d[i] + a[i] * k

type Work = enum
  workCopy = "copy"
  workAddition = "addition"
  workScale = "scale"
  workBlend = "blend"
  workProduct = "product"
  workRatio = "ratio"
  workUpdate = "update"

const manual = defined(amd64) and not defined(nimNativeBackend)
when manual:
  func refCopy(
    d, a, b, c: ptr float32, k: float32, n: int
  ) {.importc: "sf_copy", header: "${path}/tails.h".}
  func refAdd(
    d, a, b, c: ptr float32, k: float32, n: int
  ) {.importc: "sf_add", header: "${path}/tails.h".}
  func refScale(
    d, a, b, c: ptr float32, k: float32, n: int
  ) {.importc: "sf_scale", header: "${path}/tails.h".}
  func refBlend(
    d, a, b, c: ptr float32, k: float32, n: int
  ) {.importc: "sf_mix", header: "${path}/tails.h".}
  func refProduct(
    d, a, b, c: ptr float32, k: float32, n: int
  ) {.importc: "sf_product", header: "${path}/tails.h".}
  func refRatio(
    d, a, b, c: ptr float32, k: float32, n: int
  ) {.importc: "sf_ratio", header: "${path}/tails.h".}
  func refUpdate(
    d, a, b, c: ptr float32, k: float32, n: int
  ) {.importc: "sf_update", header: "${path}/tails.h".}

func plain[op: static[Work], checked: static[bool]](
    d: var openArray[float32], a, b, c: openArray[float32], k: float32
) {.noinline.} =
  when checked:
    requireDisjointOrIdentical(d, a)
    when op in {workAddition, workBlend, workProduct, workRatio}:
      requireDisjointOrIdentical(d, b)
    when op in {workProduct, workRatio}:
      requireDisjointOrIdentical(d, c)
  for i in 0 ..< d.len:
    when op == workCopy:
      d[i] = a[i]
    elif op == workAddition:
      d[i] = a[i] + b[i]
    elif op == workScale:
      d[i] = a[i] * k
    elif op == workBlend:
      d[i] = a[i] * k + b[i]
    elif op == workProduct:
      d[i] = a[i] * b[i] + c[i]
    elif op == workRatio:
      d[i] = (a[i] + b[i]) / c[i]
    else:
      d[i] = d[i] + a[i] * k

when manual:
  func reference[op: static[Work]](
      d: var openArray[float32], a, b, c: openArray[float32], k: float32
  ) {.inline.} =
    # Never form addr span[0] for an empty span.
    template start(x: untyped): untyped {.untyped.} =
      (if d.len > 0: addr x[0] else: nil)

    template call(fn: untyped) {.untyped.} =
      fn(start(d), start(a), start(b), start(c), k, d.len)

    when op == workCopy:
      call(refCopy)
    elif op == workAddition:
      call(refAdd)
    elif op == workScale:
      call(refScale)
    elif op == workBlend:
      call(refBlend)
    elif op == workProduct:
      call(refProduct)
    elif op == workRatio:
      call(refRatio)
    else:
      call(refUpdate)
else:
  func reference[op: static[Work]](
      d: var openArray[float32], a, b, c: openArray[float32], k: float32
  ) {.inline.} =
    plain[op, true](d, a, b, c, k)

# Work and implementation are static: no timed switch per pass or lane.
func run[op: static[Work], id: static[int]](
    d: var openArray[float32], a, b, c: openArray[float32], k: float32
) {.inline.} =
  when id == 0:
    plain[op, false](d, a, b, c, k)
  elif id == 1:
    when op == workCopy:
      copyLoop(d, a)
    elif op == workAddition:
      addLoop(d, a, b)
    elif op == workScale:
      scaleLoop(d, a, k)
    elif op == workBlend:
      blendLoop(d, a, b, k)
    elif op == workProduct:
      productLoop(d, a, b, c)
    elif op == workRatio:
      ratioLoop(d, a, b, c)
    else:
      updateLoop(d, a, k)
  else:
    reference[op](d, a, b, c, k)

# The timed feedback loops intentionally use identities to stay bounded.
# Before timing, distinguish all operations with one exact dyadic pass, a
# nonzero old destination and both full blocks and incomplete final blocks.
func oracle(op: Work, old, a, b, c, gain: float32): float32 {.noinline.} =
  case op
  of workCopy:
    a
  of workAddition:
    a + b
  of workScale:
    a * gain
  of workBlend:
    a * gain + b
  of workProduct:
    a * b + c
  of workRatio:
    (a + b) / c
  of workUpdate:
    old + a * gain

proc preflight[op: static[Work]]() =
  var a, b, c, d = default(array[52, float32])
  let gain = 3.25'f32
  for i in 0 ..< a.len:
    a[i] = float32(i mod 7 + 1)
    b[i] = float32(i mod 5 + 2)
    c[i] = float32(1 shl (i mod 3 + 1))
  for n in [3, 17, 32, 51]:
    for id in 0 .. 2:
      for i in 0 ..< d.len:
        d[i] = -float32(i + 1)
      template once(variant: untyped) {.untyped.} =
        run[op, variant](
          d.toOpenArray(0, n - 1),
          a.toOpenArray(0, n - 1),
          b.toOpenArray(0, n - 1),
          c.toOpenArray(0, n - 1),
          gain,
        )

      case id
      of 0:
        once(0)
      of 1:
        once(1)
      else:
        once(2)
      for i in 0 ..< d.len:
        let old = -float32(i + 1)
        let want =
          if i < n:
            oracle(op, old, a[i], b[i], c[i], gain)
          else:
            old
        if d[i] != want:
          failedAssertImpl("tail preflight mismatch: " & $op & " variant " & $id)

proc measure[op: static[Work]](n, shift: int) =
  var state = 0x9e3779b9'u32 xor uint32(n)
  let orders = trialOrders(state)
  let rounds = 2 * max(4, 16384 div max(8, n))
  var first = newSeq[float32](shift + n + 1)
  var second = newSeq[float32](shift + n + 1)
  var plus = newSeq[float32](shift + n + 1)
  var third = newSeq[float32](shift + n + 1)
  var x = first.toOpenArray(shift, shift + n - 1)
  var y = second.toOpenArray(shift, shift + n - 1)
  var b = plus.toOpenArray(shift, shift + n - 1)
  var c = third.toOpenArray(shift, shift + n - 1)
  # Exact integer oracle even under contraction. Keep gain opaque to the compiler.
  var one = 1'i32
  let gain = float32(volatileLoad(addr one))
  for i in 0 ..< n:
    when op == workProduct:
      b[i] = 1'f32
      c[i] = float32(i mod 5 + 1)
    else:
      b[i] = float32(i mod 5 + 1)
      c[i] = 1'f32
  var samples = default(array[3, Samples])
  for trial, order in orders:
    for id in order:
      for i in 0 ..< n:
        x[i] = float32(i mod 127 + 1)
        y[i] = -1'f32
      template passes(variant: untyped) {.untyped.} =
        for step in 0 ..< rounds div 2:
          run[op, variant](y, x, b, c, gain)
          when op == workUpdate:
            run[op, variant](y, x, b, c, gain)
          else:
            run[op, variant](x, y, b, c, gain)

      let start = ticks(getMonoTime())
      case id
      of 0:
        passes(0)
      of 1:
        passes(1)
      else:
        passes(2)
      let elapsed = ticks(getMonoTime()) - start
      for i in 0 ..< n:
        let initial = i mod 127 + 1
        let step =
          if op == workCopy or op == workScale or op == workUpdate:
            0
          else:
            i mod 5 + 1
        let last = initial + rounds * step
        let prev =
          if op == workUpdate:
            initial * rounds - 1
          else:
            last - step
        if x[i] != float32(last) or y[i] != float32(prev):
          failedAssertImpl("profile tail result mismatch: " & $op)
      if first[shift + n] != 0'f32 or second[shift + n] != 0'f32:
        failedAssertImpl("profile tail overrun")
      if trial != 0:
        samples[id][trial - 1] = float64(elapsed) / float64(rounds)
  const thirdName = if manual: "sse2" else: "checked-loop"
  const suffix = if usePaddedTail: "-padded" else: "-scalar"
  report($op, "loop", 4 * n, 4 * shift, rounds, samples[0])
  report($op, requestedPlanName & suffix, 4 * n, 4 * shift, rounds, samples[1])
  report($op, thirdName, 4 * n, 4 * shift, rounds, samples[2])

proc sweep(n, shift: int) =
  measure[workCopy](n, shift)
  measure[workAddition](n, shift)
  measure[workScale](n, shift)
  measure[workBlend](n, shift)
  measure[workProduct](n, shift)
  measure[workRatio](n, shift)
  measure[workUpdate](n, shift)

# No arithmetic kernel, ISA selection or reading the payload here. The same
# volatile store keeps even the zero-check control observable on every call.
proc probe[count: static[int]](
    d, a, b: openArray[float32], sink: ptr int
) {.noinline.} =
  when count >= 1:
    requireDisjointOrIdentical(d, a)
  when count >= 2:
    requireDisjointOrIdentical(d, b)
  volatileStore(sink, d.len)

proc spanCost(d, a, b: openArray[float32], label: string) =
  const rounds = 32768
  var state = 0x27182818'u32
  let orders = trialOrders(state)
  var samples = default(array[3, Samples])
  for trial, order in orders:
    for id in order:
      var marker = -1
      let start = ticks(getMonoTime())
      case id
      of 0:
        for i in 0 ..< rounds:
          probe[0](d, a, b, addr marker)
      of 1:
        for i in 0 ..< rounds:
          probe[1](d, a, b, addr marker)
      else:
        for i in 0 ..< rounds:
          probe[2](d, a, b, addr marker)
      let elapsed = ticks(getMonoTime()) - start
      if volatileLoad(addr marker) != d.len:
        failedAssertImpl("missing guard control")
      if trial != 0:
        samples[id][trial - 1] = float64(elapsed) / float64(rounds)
  for i in 0 .. 2:
    report(label, "checks-" & $i, d.len * 4, 0, rounds, samples[i])

preflight[workCopy]()
preflight[workAddition]()
preflight[workScale]()
preflight[workBlend]()
preflight[workProduct]()
preflight[workRatio]()
preflight[workUpdate]()
echo "workload,variant,bytes,offset,passes,median_ns,iqr_ns"
for n in [0, 1, 33, 1024]:
  var d = newSeq[float32](n)
  var a = newSeq[float32](n)
  var b = newSeq[float32](n)
  spanCost(d, a, b, "disjoint")
  spanCost(d, d, d, "identical")
when defined(profileSmoke):
  for n in [0, 3, 32, 33, 257]:
    sweep(n, 1)
else:
  for shift in [0, 1, 7]:
    for n in 0 .. 257:
      sweep(n, shift)
    for n in [1024, 65536]:
      sweep(n, shift)
