## Representative expressions for T6a plan-comparison check vs original `src/`.
## Covers: within-budget single/multi-input, literals, cost > 5, readsDst true/false.
import simdfony/loops, simdfony/execution, std/[assertions, syncio]

# Within PIN native budget (cost <= 5, no literals):
func affine*(x: var openArray[float32], gain, bias: float32) {.simdLoop.} =
  for i in 0 ..< x.len:
    x[i] = x[i] * gain + bias

func blend*(
    dst: var openArray[float32], a, b: openArray[float32], w: float32
) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * w + b[i]

func tripleMinus*(
    dst: var openArray[float32], a, b, c: openArray[float32]
) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * b[i] - c[i]

# Outside PIN native budget (literal or cost > 5):
when not (defined(nimNativeBackend) and defined(simdfonyLoopArray)):
  func constant*(dst: var openArray[float32]) {.simdLoop.} =
    for i in 0 ..< dst.len:
      dst[i] = 3.25'f32

  func offset*(dst: var openArray[float32], gain: float32) {.simdLoop.} =
    for i in 0 ..< dst.len:
      dst[i] = dst[i] * gain + 3.25'f32

  func six*(x: var openArray[float32], a, b, c, d, e, f: float32) {.simdLoop.} =
    for i in 0 ..< x.len:
      x[i] = x[i] + a + b + c + d + e + f

  func horner*(x: var openArray[float32], a, b, c, d, e: float32) {.simdLoop.} =
    for i in 0 ..< x.len:
      x[i] = (((a * x[i] + b) * x[i] + c) * x[i] + d) * x[i] + e

var d, a, b, c = default(array[35, float32])
for i in 0 ..< d.len:
  a[i] = float32(i)
  b[i] = 2'f32
  c[i] = 1'f32
  d[i] = float32(i)
affine(d, 2'f32, 1'f32)
assert d[3] == 7'f32
blend(d, a, b, 3'f32)
assert d[3] == 11'f32
tripleMinus(d, a, b, c)
assert d[3] == 5'f32
when not (defined(nimNativeBackend) and defined(simdfonyLoopArray)):
  constant(d)
  assert d[3] == 3.25'f32
  offset(d, 2'f32)
  assert d[3] == 9.75'f32
  six(d, 1'f32, 2'f32, 3'f32, 4'f32, 5'f32, 6'f32)
  assert d[3] == 30.75'f32
  # Vary the fixture so a constant broadcast in setup cannot hit §3.1.
  for i in 0 ..< d.len:
    d[i] = float32(7 * i)
  horner(d, 1'f32, 2'f32, 3'f32, 4'f32, 5'f32)
  assert d[3] == 214415'f32
echo "t6 plans ok"
