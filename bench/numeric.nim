## In-place x <- x * gain + bias. Alternate bias so passes depend on all
## preceding results and each pair adds exactly 1 even with FP contraction.
import simdfony/multiversion, std/[syncio, assertions, volatile]
when defined(nimNativeBackend):
  import std/monotimes
  proc now(): float64 = float64(ticks(getMonoTime())) * 1.0e-9
else:
  proc now(): float64 {.importc: "sf_now", header: "${path}/reference.h".}
  when defined(amd64):
    func manual(x: ptr float32; n: int; gain, bias: float32)
        {.importc: "sf_affine", header: "${path}/reference.h".}

func plain(x: var openArray[float32]; gain, bias: float32) {.noinline.} =
  for i in 0 ..< x.len:
    x[i] = x[i] * gain + bias

func fixed(x: var openArray[float32]; gain, bias: float32) {.noinline.} =
  let a = splat(F32s, gain)
  let b = splat(F32s, bias)
  simdMap(F32s, x, v): v * a + b

simdKernel(float32, V):
  func mapped(x: var openArray[float32]; gain, bias: float32) =
    let a = splat(V, gain)
    let b = splat(V, bias)
    simdMap(V, x, v): v * a + b

simdLoop:
  func lifted(x: var openArray[float32]; gain, bias: float32) =
    for i in 0 ..< x.len:
      x[i] = x[i] * gain + bias

func median(samples: var array[5, float64]): float64 =
  for i in 1 ..< samples.len:
    let v = samples[i]
    var j = i
    while j > 0 and samples[j-1] > v:
      samples[j] = samples[j-1]
      dec j
    samples[j] = v
  samples[2]

template measure(name, data, rounds, bias, operation: untyped) {.untyped.} =
  block:
    var samples = default(array[5, float64])
    for trial in 0 .. samples.len:
      for i in 0 ..< data.len: data[i] = float32(i mod 127)
      let start = now()
      for j in 0 ..< rounds:
        let bias = float32(j and 1)
        operation
      let elapsed = now() - start
      if trial != 0: samples[trial-1] = elapsed
      for i in 0 ..< data.len:
        if data[i] != float32((i mod 127) + (rounds div 2)):
          failedAssertImpl("numeric benchmark result mismatch")
    echo name, " (ns/pass): ", median(samples) * 1.0e9 / float64(rounds)

proc run(length, rounds: int) =
  # As in search, all implementations get the same runtime length.
  var requested = length
  let n = volatileLoad(addr requested)
  if (rounds and 1) != 0: failedAssertImpl("expected an even pass count")
  # Read once outside the timed region. Without this, GCC can fold only
  # some implementations into a subtraction rather than a multiply-add.
  var slope = -1'i32
  let gain = float32(volatileLoad(addr slope))
  var data = newSeq[float32](n)
  echo "length: ", n, " target: ", detectSimd()
  measure("Nimony loop", data, rounds, b, plain(data, gain, b))
  when defined(amd64) and not defined(nimNativeBackend):
    measure("manual SSE2", data, rounds, b, manual(addr data[0], n, gain, b))
  measure("static simdMap", data, rounds, b, fixed(data, gain, b))
  measure("simdKernel + simdMap", data, rounds, b, mapped(data, gain, b))
  measure("simdLoop", data, rounds, b, lifted(data, gain, b))

run(17, 100000)
run(4099, 1000)
run(262147, 16)
