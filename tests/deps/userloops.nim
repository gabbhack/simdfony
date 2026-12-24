import simdfony/multiversion

func linear*(values: var openArray[float32]; gain, bias: float32) {.simdLoop.} =
  ## Document the lifted routine, including the native array path.
  for i in 0 ..< values.len:
    values[i] = values[i] * gain + bias

proc nested*(span: var openArray[float32]; simdfonyVector, splat: float32) {.simdLoop.} =
  for index in 0 ..< span.len:
    span[index] = -(span[index] * span[index] - simdfonyVector) / (splat + 1'f32)

simdLoop:
  func constant*(dst: var openArray[float32]) =
    for i in 0 ..< dst.len: dst[i] = 3.25'f32
# The pinned native vectorizer mis-broadcasts f32 literals. Keep a test of
# the literal in a compound expression as well as a bare constant store.
simdLoop:
  func offset*(dst: var openArray[float32]; gain: float32) =
    for i in 0 ..< dst.len: dst[i] = dst[i] * gain + 3.25'f32

# Both exceed the native vectorizer's register budget on the pinned version.
func six*(x: var openArray[float32]; a, b, c, d, e, f: float32) {.simdLoop.} =
  for i in 0 ..< x.len: x[i] = x[i] + a + b + c + d + e + f

func horner*(x: var openArray[float32]; a, b, c, d, e: float32) {.simdLoop.} =
  for i in 0 ..< x.len:
    x[i] = (((a*x[i] + b)*x[i] + c)*x[i] + d)*x[i] + e
