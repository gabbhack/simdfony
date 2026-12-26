## Cross-module exported simdLoop and simdLoopWith routines for T6a tests.
import simdfony/loops

func linear*(values: var openArray[float32]; gain, bias: float32) {.simdLoopWith(linearWith).} =
  ## Document the lifted routine, including the native array path.
  for i in 0 ..< values.len:
    values[i] = values[i] * gain + bias

proc nested*(span: var openArray[float32]; simdfonyPack, splat: float32) {.simdLoopWith(nestedWith).} =
  for index in 0 ..< span.len:
    span[index] = -(span[index] * span[index] - simdfonyPack) / (splat + 1'f32)

simdLoopWith(constantWith):
  func constant*(dst: var openArray[float32]) =
    for i in 0 ..< dst.len: dst[i] = 3.25'f32

simdLoopWith(offsetWith):
  func offset*(dst: var openArray[float32]; gain: float32) =
    for i in 0 ..< dst.len: dst[i] = dst[i] * gain + 3.25'f32

func six*(x: var openArray[float32]; a, b, c, d, e, f: float32) {.simdLoopWith(sixWith).} =
  for i in 0 ..< x.len: x[i] = x[i] + a + b + c + d + e + f

func horner*(x: var openArray[float32]; a, b, c, d, e: float32) {.simdLoopWith(hornerWith).} =
  for i in 0 ..< x.len:
    x[i] = (((a * x[i] + b) * x[i] + c) * x[i] + d) * x[i] + e

func blend*(dst: var openArray[float32]; a, b: openArray[float32];
            gain: float32) {.simdLoopWith(blendWith).} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * gain + b[i]

func blendOnly*(dst: var openArray[float32]; a, b: openArray[float32];
                gain: float32) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * gain + b[i]

func triplePlus*(dst: var openArray[float32];
                 a, b, c: openArray[float32]) {.simdLoopWith(triplePlusWith).} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * b[i] + c[i]

func tripleMinus*(dst: var openArray[float32];
                  a, b, c: openArray[float32]) {.simdLoopWith(tripleMinusWith).} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * b[i] - c[i]

func withUnused*(dst: var openArray[float32]; unused: openArray[float32];
                 k: float32) {.simdLoopWith(withUnusedWith).} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i] + k

func withDiscards*(dst: var openArray[float32]; _: float32; k: float32;
                   _: float32) {.simdLoopWith(withDiscardsWith).} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i] * k
