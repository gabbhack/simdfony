## Same three equal-length, disjoint spans for every implementation. Alternate
## destinations so every pass consumes its predecessor, even in a short run.
import simdfony/multiversion, simdfony/private/loopplan, std/[assertions, monotimes, syncio, volatile]
include trials

func blend(dst: var openArray[float32]; a, b: openArray[float32]; gain: float32) {.simdLoop.} =
  for i in 0 ..< dst.len: dst[i] = a[i] * gain + b[i]

func plain(dst: var openArray[float32]; a, b: openArray[float32]; gain: float32) {.noinline.} =
  for i in 0 ..< dst.len: dst[i] = a[i] * gain + b[i]

when defined(amd64) and not defined(nimNativeBackend):
  const referenceName = "sse2"
  func manual(dst, a, b: ptr float32; n: int; gain: float32)
    {.importc: "sf_blend", header: "${path}/reference.h".}
  func reference(dst: var openArray[float32]; a, b: openArray[float32]; gain: float32) {.inline.} =
    manual(addr dst[0], addr a[0], addr b[0], dst.len, gain)
else:
  const referenceName = "pack4"
  func reference(dst: var openArray[float32]; a, b: openArray[float32]; gain: float32) {.noinline.} =
    let weight = F32x4.splat(gain)
    var i = 0
    while i <= dst.len - 4:
      dst.store(i, F32x4.load(a, i) * weight + F32x4.load(b, i))
      inc i, 4
    while i < dst.len:
      dst[i] = a[i] * gain + b[i]
      inc i

template pairsOfPasses(x, y, b, gain, rounds, kernel: untyped) {.untyped.} =
  for i in 0 ..< rounds div 2:
    kernel(y, x, b, gain)
    kernel(x, y, b, gain)

proc measure(n, shift: int) =
  var state = 0x9e3779b9'u32 xor uint32(n)
  let orders = trialOrders(state)
  let rounds = 2 * max(2, 32768 div n)
  var a = newSeq[float32](n+shift)
  var outbuf = newSeq[float32](n+shift)
  var addends = newSeq[float32](n+shift)
  var x = a.toOpenArray(shift, shift+n-1)
  var y = outbuf.toOpenArray(shift, shift+n-1)
  var b = addends.toOpenArray(shift, shift+n-1)
  # Keep a real multiply while the oracle stays exact even with contraction.
  var one = 1'i32
  let gain = float32(volatileLoad(addr one))
  for i in 0 ..< n: b[i] = float32(i mod 5 + 1)
  var samples = default(array[3, Samples])
  for trial, order in orders:
    for id in order:
      for i in 0 ..< n:
        x[i] = float32(i mod 127)
        y[i] = -1'f32
      let start = ticks(getMonoTime())
      case id
      of 0: pairsOfPasses(x, y, b, gain, rounds, plain)
      of 1: pairsOfPasses(x, y, b, gain, rounds, blend)
      else: pairsOfPasses(x, y, b, gain, rounds, reference)
      let elapsed = ticks(getMonoTime()) - start
      for i in 0 ..< n:
        let step = i mod 5 + 1
        let last = i mod 127 + rounds * step
        if x[i] != float32(last) or y[i] != float32(last-step) or b[i] != float32(step):
          failedAssertImpl("profile blend result mismatch")
      if trial != 0: samples[id][trial-1] = float64(elapsed) / float64(rounds)
  report("blend", "loop", 4*n, 4*shift, rounds, samples[0])
  report("blend", "simdLoop-" & $requestedPlan, 4*n, 4*shift, rounds, samples[1])
  report("blend", referenceName, 4*n, 4*shift, rounds, samples[2])

echo "workload,variant,bytes,offset,passes,median_ns,iqr_ns"
when defined(profileSmoke):
  measure(65, 1)
else:
  for shift in [0, 1, 7]:
    for n in [3, 4, 5, 15, 16, 17, 31, 32, 33, 1024, 4096, 65536]: measure(n, shift)
    when defined(profileFull):
      measure(1048576, shift)
      measure(16777216, shift)
