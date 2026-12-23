import simdfony/multiversion

simdLoop:
  func linear*(values: var openArray[float32]; gain, bias: float32) =
    for i in 0 ..< values.len:
      values[i] = values[i] * gain + bias

simdLoop:
  proc nested*(span: var openArray[float32]; simdfonyVector, splat: float32) =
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
