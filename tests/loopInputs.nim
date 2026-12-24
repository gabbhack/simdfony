import simdfony/multiversion, std/[assertions, syncio]

func blend(dst: var openArray[float32]; a, b: openArray[float32]; weight: float32) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * weight + b[i]

# Deliberately no second span: even an unused input would select mapInputs.
func affine(x: var openArray[float32]; gain, bias: float32) {.simdLoop.} =
  for i in 0 ..< x.len:
    x[i] = x[i] * gain + bias

proc check() =
  var x, y, output = default(array[131, float32])
  for i in 0 ..< x.len:
    x[i] = float32(i)
    y[i] = float32(3*i+1)
  for n in 0 .. x.len:
    for i in 0 ..< output.len: output[i] = -1'f32
    blend(output.toOpenArray(0,n-1), x.toOpenArray(0,n-1), y.toOpenArray(0,n-1), 2'f32)
    for i in 0 ..< n: assert output[i] == float32(5*i+1)
    for i in n ..< output.len: assert output[i] == -1'f32
    affine(output.toOpenArray(0,n-1), -2'f32, 3'f32)
    for i in 0 ..< n: assert output[i] == float32(1-10*i)
    for i in n ..< output.len: assert output[i] == -1'f32
    # No ceiling: exercise identical and overlapping inputs on SVE/RVV too.
    blend(output.toOpenArray(0,n-1), output.toOpenArray(0,n-1), y.toOpenArray(0,n-1), 2'f32)
    for i in 0 ..< n: assert output[i] == float32(3-17*i)
    if n < x.len:
      blend(output.toOpenArray(0,n-1), x.toOpenArray(0,n-1), x.toOpenArray(1,n), 2'f32)
      for i in 0 ..< n: assert output[i] == float32(3*i+1)
    for i in n ..< output.len: assert output[i] == -1'f32

proc update(dst: var openArray[float32]; gain: float32; src: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i] + src[i] * gain

proc aliasing() =
  for level in scalar .. avx512:
    var data = default(array[130, float32])
    for i in 0 ..< data.len: data[i] = float32(i)
    # Adjacent spans, then an input identical to the output, and two
    # overlapping read-only spans disjoint from the destination.
    blend(data.toOpenArray(0,64), data.toOpenArray(65,129), data.toOpenArray(0,64), 2'f32, level)
    for i in 0 ..< 65: assert data[i] == float32(3*i+130)
    blend(data.toOpenArray(0,63), data.toOpenArray(65,128), data.toOpenArray(66,129), 2'f32, level)
    for i in 0 ..< 64: assert data[i] == float32(3*i+196)
    update(data, 2'f32, data, level)
    for i in 0 ..< 64: assert data[i] == float32(3*(3*i+196))

func triple(dst: var openArray[float32]; a, b, c: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * b[i] - c[i]

# Forced native array mode deliberately rejects expressions over budget.
when not (defined(nimNativeBackend) and defined(simdfonyLoopArray)):
  func repeated(dst: var openArray[float32]; a, b, c: openArray[float32]) {.simdLoop.} =
    for i in 0 ..< dst.len:
      dst[i] = a[i] * b[i] - c[i] + a[i] + dst[i]

proc threeInputs() =
  var x, y, z, dst = default(array[66, float32])
  for n in 0 .. 65:
    for i in 0 .. 65:
      x[i] = float32(i)
      y[i] = 3'f32
      z[i] = float32(i+1)
      dst[i] = -7'f32
    let a = x.toOpenArray(0,n-1)
    let b = y.toOpenArray(0,n-1)
    let c = z.toOpenArray(0,n-1)
    var d = dst.toOpenArray(0,n-1)
    triple(d, a, b, c)
    for i in 0 ..< n: assert d[i] == float32(2*i-1)
    when not (defined(nimNativeBackend) and defined(simdfonyLoopArray)):
      repeated(d, a, b, c)
      for i in 0 ..< n: assert d[i] == float32(5*i-2)
      repeated(d, d, d, d)
      for i in 0 ..< n: assert d[i] == float32((5*i-2)*(5*i-1))
    for i in 0 ..< n: d[i] = float32(i)
    triple(d, d, d, d)
    for i in 0 ..< n: assert d[i] == float32(i*i-i)
    assert dst[n] == -7'f32

check()
aliasing()
threeInputs()
echo "multi-input loops ok"
