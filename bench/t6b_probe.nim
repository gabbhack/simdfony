## §11.3 paired benchmark for T6b (native amd64 policy on NEXT c50870a1).
## Compares:
##   id=0: plain ordinary `for` loop with f32 literal (control)
##   id=1: `simdLoop` with f32 literal: `x[i] = x[i] * k + 3.25'f32`
##   id=2: `simdLoop` with 6 additions: `x[i] = x[i] + a + b + c + d + e + f`
## Verifies every element outside the timer. Warmup trial 0 is excluded.
import simdfony/loops, std/[monotimes, syncio, assertions, volatile]

func lit*(x: var openArray[float32], k: float32) {.simdLoop.} =
  for i in 0 ..< x.len:
    x[i] = x[i] * k + 3.25'f32

func six*(x: var openArray[float32], a, b, c, d, e, f: float32) {.simdLoop.} =
  for i in 0 ..< x.len:
    x[i] = x[i] + a + b + c + d + e + f

func plain*(x: var openArray[float32], k: float32) {.noinline.} =
  for i in 0 ..< x.len:
    x[i] = x[i] * k + 3.25'f32

proc measure(n: int) =
  const rounds = 1023
  var one = 1'i32
  let k = float32(volatileLoad(addr one))
  var x = newSeq[float32](n)
  for trial in 0 .. 9:
    for t in 0 .. 2:
      let id = (trial + t) mod 3
      for i in 0 ..< n:
        x[i] = float32(i mod 127)
      let start = ticks(getMonoTime())
      case id
      of 0:
        for j in 0 ..< rounds:
          plain(x, k)
      of 1:
        for j in 0 ..< rounds:
          lit(x, k)
      else:
        for j in 0 ..< rounds:
          six(x, k, 2'f32, 3'f32, 4'f32, 5'f32, 6'f32)
      let elapsed = ticks(getMonoTime()) - start
      let step = if id == 2: 21'f32 else: 3.25'f32
      for i in 0 ..< n:
        if x[i] != float32(i mod 127) + float32(rounds) * step:
          failedAssertImpl("wrong value")
      if trial > 0:
        echo id, ",", float64(elapsed) / float64(rounds)

measure(1025)
