import simdfony, std/[assertions, syncio]

proc masks() =
  for n in 0 .. 64:
    let m = firstN(U8x64, n)
    assert countTrue(m) == n
    assert lastTrue(m) == n-1
    assert none(m) == (n == 0)
    assert any(m) == (n != 0)
    assert all(m) == (n == 64)
    assert all(m or not m)
    assert none(m and not m)
    assert none(m xor m)
    assert firstTrue(not m) == (if n == 64: -1 else: n)
    for i in 0 ..< 64: assert m[i] == (i < n)
  assert all(fromBitMask(F32x4, high(uint64)))
  assert toBitMask(not firstN(U8x16, 5)) == 65504'u64
  assert none(firstN(U8x16, -1))
  assert all(firstN(U8x16, 100))

proc memory() =
  var x = default(array[66, byte])
  for i in 0 ..< x.len: x[i] = byte(i + 1)
  for i in 0 .. x.len:
    let v = loadPart(U8x32, x, i)
    assert v.count == min(32, x.len - i)
    var y = default(array[66, byte])
    storePart(y, i, v.value, v.count)
    for j in 0 ..< y.len:
      if j >= i and j < i + v.count: assert x[j] == y[j]
      else: assert y[j] == 0
    assert all(eq(v.value, zero(U8x32)) xor firstN(U8x32, v.count))
  var z = default(array[8, int32])
  let a = iota(I32x4)
  let b = splat(I32x4, 33'i32)
  storeInterleaved(z, 0, a, b)
  assert z[4] == 2 and z[7] == 33
  let pair = loadInterleaved(I32x4, z, 0)
  assert all(eq(pair.a, a)) and all(eq(pair.b, b))
  scatter(z, [0, 0, 7, 6], a)
  when sizeof(int) == 8:
    var overlap = [1, 2, 3, 0]
    scatter(overlap, overlap, iota(I64x4))
    assert overlap[0] == 3 and overlap[1] == 0 and overlap[2] == 1 and overlap[3] == 2
    scatter(overlap, overlap, splat(I64x4, 9'i64))
    for value in overlap: assert value == 9
  let g = gather(I32x4, z, [0, 6, 6, 7])
  assert g[0] == 1 and g[1] == 3 and g[2] == 3 and g[3] == 2
  let h = shuffle(a, b, [2, 4, -1, 8])
  assert h[0] == 2 and h[1] == 33 and h[2] == 0 and h[3] == 0
  assert swizzle(a, [3, 2, 1, 0])[1] == 2
  for bits in 0 .. 15:
    let m = fromBitMask(I32x4, uint64(bits))
    assert all(eq(expand(compress(a, m), m), masked(m, a)))

proc integers() =
  let a = splat(U8x16, 200'u8)
  assert (a + a)[0] == 144
  assert (a * a)[1] == 64
  assert satAdd(a, a)[1] == 255
  assert satSub(zero(U8x16), a)[0] == 0
  let s = splat(I8x16, -100'i8)
  assert (s + s)[0] == 56
  assert satAdd(s, s)[0] == -128
  assert satSub(zero(I8x16) - s, s)[1] == 127
  assert (s shr 1)[0] == -50
  assert (a shl 8)[0] == 200
  assert rotateLeft(a, 2)[2] == 35
  assert all(eq(rotateRight(rotateLeft(a, 11), 3), a))
  assert andNot(a, a)[0] == 0
  assert (a and not a)[1] == 0 and (a xor a)[0] == 0
  let x = iota(U8x64)
  assert reduceAdd(masked(ge(x, splat(U8x64, 32'u8)), x)) == 240
  let w = widen(U16x16, a)
  assert all(eq(narrow(U8x16, w), a))
  assert convert(F32x4, iota(I32x4))[3] == 3'f32
  assert all(eq(reinterpret(U8x16, reinterpret(U64x2, a)), a))
  assert (splat(I64x2, high(int64)) + splat(I64x2, 1'i64))[0] == low(int64)
  assert (iota(U32x8) * iota(U32x8))[7] == 49
  assert reduceMax(iota(I16x8)) == 7

proc floats() =
  let x = iota(F32x4)
  let y = splat(F32x4, 2'f32)
  assert reduceAddOrdered(x) == 6'f32
  assert reduceMin(x) == 0'f32
  assert reduceMax(x) == 3'f32
  assert reduceAdd(x / y) == 3'f32
  assert mulAdd(x, y, x)[3] == 9'f32
  assert mulAddSeparate(x, y, x)[3] == 9'f32
  let p = splat(F32x4, 1.0001220703125'f32)
  let q = splat(F32x4, 0.9998779296875'f32)
  assert mulAddSeparate(p, q, splat(F32x4, -1'f32))[0] == 0'f32
  assert countTrue(ne(x, y)) == 3
  assert countTrue(le(x, y)) == 3
  assert countTrue(gt(x, y)) == 1
  assert countTrue(lt(x, y)) == 2
  assert clamp(x, y, y)[0] == 2'f32
  assert sqrt(x * x)[3] == 3'f32
  const highBit = 1'u64 shl 63
  let upper = [9223372036854775808.0, 13835058055282163712.0, 18446744073709549568.0, 42.0]
  let ints = convert(U64x4, load(F64x4, upper, 0))
  assert ints[0] == highBit and ints[1] == 0xc000000000000000'u64
  assert ints[2] == 0xfffffffffffff800'u64 and ints[3] == 42
  assert convert(U64x2, splat(Pack[2, float32], 13835058055282163712'f32))[1] == 0xc000000000000000'u64
  let z = splat(F64x2, -1.75)
  assert abs(z)[0] == 1.75 and round(z)[0] == -2.0
  assert floor(z)[0] == -2.0 and ceil(z)[1] == -1.0
  let nan = splat(F64x2, NaN)
  assert none(eq(nan, nan)) and all(ne(nan, z))
  assert min(z, nan)[0] == -1.75
  assert reinterpret(U64x2, min(splat(F64x2, -0.0), zero(F64x2)))[0] == (1'u64 shl 63)

masks()
memory()
integers()
floats()

# Public operators are functions, not textual substitutions at the call site.
proc operand(calls: var int): U8x16 =
  inc calls
  splat(U8x16, 3'u8)
proc evaluation() =
  var calls = 0
  let x = operand(calls) + operand(calls)
  assert calls == 2 and x[0] == 6 and x[15] == 6
  assert lanes(I8x32) == 32 and lanes(I64x8) == 8
  assert lanes(U16x16) == 16 and lanes(F64x4) == 4
evaluation()
echo "core ok"
