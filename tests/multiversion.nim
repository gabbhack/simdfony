import std/[syncio, assertions]
import simdfony/dispatch, deps/userkernels, deps/userloops

func lanes16(level: SimdLevel): int =
  case level
  of scalar: 1
  of simd128: 8
  of avx2: 16
  of avx512: 32

proc check(level: SimdLevel) =
  let w = lanes16(supported(level))
  assert howWide(level) == w
  var seen = 0
  observe(seen, 1, 2, 3, level)
  assert seen == 7 + max(1, w div 4)
  var floats = default(array[132, float32])
  var bytes = default(array[132, byte])
  for n in 0 .. 130:
    for i in 0 ..< floats.len:
      floats[i] = float32(i)
      bytes[i] = byte(i mod 4)
    affine(floats.toOpenArray(1, n), 3'f32, -2'f32, level)
    for i in 0 ..< floats.len:
      let expected = if i > 0 and i <= n: i * 3 - 2 else: i
      assert floats[i] == float32(expected)
    assert matches(bytes.toOpenArray(1, n), 0'u8, level) == n div 4
    assert matches(bytes.toOpenArray(1, n), 99'u8, level) == 0

var data = [1'f32, 2'f32]
affine(data, 2'f32, 1'f32)
assert data[0] == 3'f32 and data[1] == 5'f32
assert howWide() == lanes16(detectSimd())
for level in scalar .. avx512: check(level)
echo "plugin lanes: ", howWide()


proc testLoops(level: SimdLevel; auto: bool = false) =
  var x = default(array[261, float32])
  for n in 0 .. 259:
    for i in 0 ..< x.len: x[i] = float32(i)
    if auto:
      linear(x.toOpenArray(1, n), 3'f32, 1'f32)
      nested(x.toOpenArray(1, n), 2'f32, 3'f32)
    else:
      linear(x.toOpenArray(1, n), 3'f32, 1'f32, level)
      nested(x.toOpenArray(1, n), 2'f32, 3'f32, level)
    for i in 0 ..< x.len:
      let v = float32(i*3+1)
      let expected = if i > 0 and i <= n: -(v*v - 2'f32)/4'f32 else: float32(i)
      assert x[i] == expected
    if auto: constant(x.toOpenArray(1, n))
    else: constant(x.toOpenArray(1, n), level)
    for i in 0 ..< x.len:
      let expected = if i > 0 and i <= n: 3.25'f32 else: float32(i)
      assert x[i] == expected
    if auto: offset(x.toOpenArray(1, n), 2'f32)
    else: offset(x.toOpenArray(1, n), 2'f32, level)
    for i in 0 ..< x.len:
      let expected = if i > 0 and i <= n: 9.75'f32 else: float32(i)
      assert x[i] == expected

for level in scalar .. avx512: testLoops(level)
testLoops(scalar, true)
linear(data, 4'f32, -1'f32)
assert data[0] == 11'f32 and data[1] == 19'f32
echo "loop plugin ok"

var longForm = default(array[65,float32])
six(longForm, 1'f32, 2'f32, 3'f32, 4'f32, 5'f32, 6'f32)
for v in longForm: assert v == 21'f32
horner(longForm, 1'f32, 2'f32, 3'f32, 4'f32, 5'f32)
for v in longForm: assert v == 214415'f32

# Only scalable builds need to distinguish omission of the last argument.
when defined(simdfonyScalable) and not defined(simdfonyScalar):
  let callback: proc(x: var openArray[float32]; a,b: float32; cap: SimdLevel) = linear
else:
  let callback = userloops.linear
callback(data, 2'f32, 1'f32, simd128)
assert data[0] == 23'f32 and data[1] == 39'f32

# A default ceiling is still a parameter of the routine type. Keep the
# documented adapter usable with a callback expecting the original signature.
proc applyLinear(xs: var openArray[float32]; gain, bias: float32) =
  userloops.linear(xs, gain, bias)
let uncapped: proc(xs: var openArray[float32]; a, b: float32) = applyLinear
uncapped(data, 2'f32, 1'f32)
assert data[0] == 47'f32 and data[1] == 79'f32
