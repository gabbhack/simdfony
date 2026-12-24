import simdfony, std/[assertions, options, syncio, math]

proc sums() =
  assert reduceAddAs(uint16, U8x64.splat(255'u8)) == 16320'u16
  assert reduceAddAs(int16, U8x64.splat(255'u8)) == 16320'i16
  assert reduceAddAs(int32, Pack[64, int16].splat(low(int16))) == -2097152'i32
  assert reduceAddAs(int64, Pack[64, int32].splat(low(int32))) == -137438953472'i64
  assert reduceAddAs(uint64, Pack[64, uint32].splat(high(uint32))) == 274877906880'u64
  assert reduceAddAs(int64, Pack[1, int64].splat(low(int64))) == low(int64)
  for part in [255'u8, 255'u8].activePacks(U8x64):
    assert part.reduceAdd == 254'u8
    assert reduceAddAs(uint16, part) == 510'u16

proc narrowing() =
  let x = I32x4.load([-10'i32, 0, 128, 300], 0)
  let y = Pack[4, byte].narrowSat(x)
  assert y[0] == 0 and y[1] == 0 and y[2] == 128 and y[3] == 255
  let bounds = I64x2.load([low(int64), high(int64)], 0)
  let signed = Pack[2, int8].narrowSat(bounds)
  assert signed[0] == -128 and signed[1] == 127
  let top = U64x2.splat(high(uint64))
  assert Pack[2, int32].narrowSat(top)[0] == high(int32)
  assert Pack[2, uint32].narrowSat(top)[0] == high(uint32)

proc oneLane() =
  for part in [42'i32].activePacks(Pack[1, int32]):
    assert part.reduceAdd == 42 and part.reduceAddOrdered == 42
    assert part.reduceMin.get == 42 and part.reduceMax.get == 42
  for part in [-0'f32].activePacks(Pack[1, float32]):
    assert U32x4.reinterpret(F32x4.splat(part.reduceAdd))[0] == 0x80000000'u32
    assert U32x4.reinterpret(F32x4.splat(part.reduceAddOrdered))[0] == 0x80000000'u32
  let empty = default(ActivePack[1, int32])
  assert empty.reduceAdd == 0 and empty.reduceAddOrdered == 0
  assert empty.reduceMin.isNone and empty.reduceMax.isNone

proc activeMath() =
  let empty = default(ActivePack[4, float32])
  assert empty.reduceMin.isNone and empty.reduceMax.isNone and empty.reduceAdd == 0
  let one = F32x4.splat(1'f32)
  let a = [2'f32, 4, 8]
  for part in a.activePacks(F32x4):
    assert part.reduceMin.get == 2 and part.reduceMax.get == 8
    assert (F32x4.zero - part).reduceMax.get == -2
    assert (part * (one + one)).reduceAdd == 28
    assert (one / part).reduceAdd == 0.875'f32
    assert (part / part).reduceAdd == 3
    assert (part / one).reduceAdd == 14
    for shorter in [1'f32, 2].activePacks(F32x4):
      assert (part + shorter).reduceAdd == 9
      assert (shorter - part).reduceAdd == -3
  for part in [-0'f32].activePacks(F32x4):
    assert U32x4.reinterpret(F32x4.splat(part.reduceAdd))[0] == 0x80000000'u32
  for part in [float32(NaN), 1'f32].activePacks(F32x4):
    assert part.reduceMin.get != part.reduceMin.get

proc dots() =
  let a = [16777216'f32, 1'f32, -16777216'f32]
  let b = [1'f32, 1'f32, 1'f32]
  assert a.dotOrdered(b) == 0'f32 and a.dotWide(b) == 1.0
  # (1+2^-13)*(1-2^-13) rounds to 1 in binary32. Fusing the preceding
  # -1 into that product would instead leave the exact -2^-26 residual.
  let x = [-1'f32, 1.0001220703125'f32]
  let y = [1'f32, 0.9998779296875'f32]
  assert x.dotOrdered(y) == 0'f32 and x.dotWide(y) < 0.0
  let big = [1.0e30'f32]
  assert big.dotWide(big) > 1.0e59 and big.dotWide(big) < 1.0e61
  assert a.toOpenArray(0,-1).dotWide(b.toOpenArray(0,-1)) == 0.0

sums()
narrowing()
oneLane()
activeMath()
dots()
echo "numeric policies ok"
