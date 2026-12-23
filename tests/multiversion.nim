import std/[syncio, assertions]
import simdfony/dispatch, deps/userkernels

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
