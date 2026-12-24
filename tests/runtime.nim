import simdfony, simdfony/dispatch, std/[assertions, syncio]
from simdfony/private/trusted/selection import capLevel

for host in scalar .. avx512:
  for request in scalar .. avx512:
    assert ord(capLevel(host, request)) == min(ord(host), ord(request))

proc verify(level: SimdLevel) =
  assert supported(level) == capLevel(detectSimd(), level)
  var x, y = default(array[138,float32])
  var data = default(array[138,byte])
  for n in 0 .. x.len:
    var s = 0'f32
    for i in 0 ..< n:
      x[i] = float32(i mod 7 - 2)
      y[i] = float32(i)
      s += x[i] * y[i]
      data[i] = byte(i mod 5)
    let xs = x.toOpenArray(0,n-1)
    assert dot(level, xs, y.toOpenArray(0,n-1)) == s
    axpy(level, y.toOpenArray(0,n-1), xs, -2'f32)
    for i in 0 ..< n: assert y[i] == float32(i) - 2'f32*x[i]
    assert isAscii(level, data.toOpenArray(0,n-1))
    assert countByte(level, data.toOpenArray(0,n-1), 0'u8) == (n+4) div 5
    assert findByte(level, data.toOpenArray(0,n-1), 255'u8) == -1
    for i in 0 ..< n:
      data[i] = 255'u8
      assert not isAscii(level, data.toOpenArray(0,n-1))
      assert findByte(level, data.toOpenArray(0,n-1), 255'u8) == i
      assert countByte(level, data.toOpenArray(0,n-1), 255'u8) == 1
      data[i] = byte(i mod 5)
  echo level, " -> ", supported(level)
verify(scalar)
verify(simd128)
verify(avx2)
verify(avx512)

# Cancellation within a 4-lane accumulator gives 1; reducing eight
# independent products gives 0. A static V3/V4 preference is not a ceiling.
when not defined(simdfonyScalar):
  if supported(simd128) == simd128:
    let a = [1.0e20'f32, 1'f32, 0'f32, 0'f32, -1.0e20'f32, 0'f32, 0'f32, 0'f32]
    let b = [1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32]
    assert dot(simd128, a, b) == dot(F32x4, a, b)
