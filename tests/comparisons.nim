import simdfony, std/[assertions, syncio]

proc check[N: static[int]](t: typedesc[Pack[N, byte]]) =
  # Mix lanes as well as trying every (x,y) pair. Include partial words,
  # partial hardware registers and adjacent 0x00/0x01 differences.
  var x, y = default(array[N, byte])
  var base = 0
  while base < 65536:
    for i in 0 ..< N:
      let v = ((base + i) * 40503) and 65535
      x[i] = byte(v shr 8)
      y[i] = byte(v and 255)
    let a = load(t, x, 0)
    let b = load(t, y, 0)
    let same = eq(a,b)
    let below = lt(a,b)
    let above = gt(a,b)
    assert toBitMask(ne(a,b)) == toBitMask(not same)
    assert toBitMask(ge(a,b)) == toBitMask(not below)
    assert toBitMask(le(a,b)) == toBitMask(not above)
    for i in 0 ..< N:
      assert same[i] == (x[i] == y[i])
      assert below[i] == (x[i] < y[i])
      assert above[i] == (x[i] > y[i])
    base += N
  for i in 0 ..< N:
    x[i] = byte(i and 1)
    y[i] = 0'u8
  let alternating = eq(load(t, x, 0), load(t, y, 0))
  assert countTrue(alternating) == (N + 1) div 2
  assert lastTrue(alternating) == (N-1) - ((N-1) mod 2)
  assert all(ge(load(t, x, 0), load(t, y, 0)))

check(Pack[7, byte])
check(Pack[8, byte])
check(Pack[15, byte])
check(U8x16)
check(Pack[23, byte])
check(U8x32)
check(Pack[63, byte])
check(U8x64)
echo "all byte pairs ok"
