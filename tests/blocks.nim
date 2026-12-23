import simdfony, std/[assertions, syncio]

func len(x: openArray[byte]): int = 2

proc amplify(values: var openArray[float32]; factor: float32) =
  let gain = splat(F32s, factor)
  simdMap(F32s, values, sample):
    sample * gain

proc verify() =
  var x = default(array[102, float32])
  for n in 0 .. 100:
    for i in 0 ..< x.len: x[i] = float32(i)
    amplify(x.toOpenArray(1, n), 3'f32)
    for i in 0 ..< x.len:
      let gain = if i > 0 and i <= n: 3'f32 else: 1'f32
      assert x[i] == float32(i) * gain
  var data = default(array[35, byte])
  let span = 4
  let width = 17
  let i = splat(U8x16, 200'u8)
  simdMap(U8x16, data, v):
    satAdd(v, i)
  simdMap(U8x16, data, v):
    satAdd(v, i)
  for value in data: assert value == 255'u8
  assert span == 4 and width == 17

proc mappedSpan(xs: var openArray[byte]; calls: var int): var openArray[byte] =
  inc calls
  return xs

proc evaluateOnce() =
  # Include empty, exact and partial spans and a non-power-of-two width.
  var x = default(array[36, byte])
  for n in 0 .. x.len:
    for i in 0 ..< x.len: x[i] = 100'u8
    var views = 0
    var transforms = 0
    let current = Pack[3, byte].splat(1'u8)
    simdMap(Pack[3, byte], mappedSpan(x.toOpenArray(0, n-1), views), v):
      inc transforms
      v + current
    assert views == 1 and transforms == (n + 2) div 3
    for i in 0 ..< x.len:
      if i < n: assert x[i] == 101'u8
      else: assert x[i] == 100'u8

verify()
evaluateOnce()
echo "block API ok"
