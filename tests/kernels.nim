import simdfony, std/[assertions, syncio]

proc bytes() =
  var data = default(array[163, byte])
  for i in 0 ..< data.len: data[i] = byte((i*13 + 251) mod 256)
  data[17] = 0'u8
  data[64] = 0'u8
  var checked = 0
  for start in 0 ..< 32:
    for size in 0 .. 131:
      let xs = data.toOpenArray(start, start+size-1)
      var freq = default(array[256, int])
      var first = default(array[256, int])
      var ascii = true
      for i in 0 ..< size:
        let c = xs[i]
        if freq[c] == 0: first[c] = i+1
        inc freq[c]
        if c > 127: ascii = false
      assert isAscii(xs) == ascii
      for k in 0 ..< 256:
        assert findByte(xs, byte(k)) == first[k]-1
        assert countByte(xs, byte(k)) == freq[k]
        inc checked
  for i in 0 ..< data.len: data[i] = 127'u8
  assert isAscii(data)
  assert countByte(data, 127'u8) == data.len
  for i in 0 ..< data.len:
    data[i] = 128'u8
    assert not isAscii(data)
    assert findByte(U8x64, data, 128'u8) == i
    assert countByte(U8x32, data, 128'u8) == 1
    assert findByte(Pack[1, byte], data, 128'u8) == i
    data[i] = 127'u8
  echo "byte checks: ", checked

proc numeric() =
  var x, y = default(array[100, float32])
  for n in 0 .. 100:
    var expected = 0'f32
    for i in 0 ..< x.len:
      x[i] = float32(i mod 5 - 2)
      y[i] = float32(i)
      if i < n: expected += x[i] * y[i]
    let xs = x.toOpenArray(0, n-1)
    assert dot(xs, y.toOpenArray(0, n-1)) == expected
    assert dot(F32x16, xs, y.toOpenArray(0, n-1)) == expected
    axpy(y.toOpenArray(0, n-1), xs, 3'f32)
    for i in 0 ..< x.len:
      if i < n: assert y[i] == float32(i) + 3'f32 * x[i]
      else: assert y[i] == float32(i)
  echo "numeric checks ok"
bytes()
numeric()
echo "scalable bytes: ", scalableBytes()

# Cross multiple full vectors even on a 2048-bit SVE implementation.
proc longTails() =
  var x, y = default(array[521, float32])
  var text = default(array[521, byte])
  for n in 1 .. 521:
    for i in 0 ..< n:
      x[i] = 2'f32
      y[i] = 1'f32
      text[i] = 127'u8
    text[n-1] = 128'u8
    let data = text.toOpenArray(0, n-1)
    assert findByte(data, 128'u8) == n-1 and countByte(data, 127'u8) == n-1
    assert not isAscii(data)
    let input = x.toOpenArray(0, n-1)
    assert dot(input, y.toOpenArray(0, n-1)) == float32(2*n)
    axpy(y.toOpenArray(0, n-1), input, 4'f32)
    for i in 0 ..< n: assert y[i] == 9'f32
longTails()
