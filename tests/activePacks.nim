import simdfony, std/[assertions, syncio]

proc check[N: static[int]](xs: openArray[byte]; V: typedesc[Pack[N, byte]]) =
  var offset = 0
  let zero = V.zero
  let one = V.splat(1'u8)
  for part in xs.activePacks(V):
    let n = min(N, xs.len - offset)
    let z = part.eq(zero)
    let nz = not z
    let both = z or part.eq(one)
    var zeros = 0
    var ones = 0
    var first = -1
    var last = -1
    for i in 0 ..< n:
      if xs[offset+i] == 0:
        inc zeros
        if first < 0: first = i
        last = i
      if xs[offset+i] == 1: inc ones
    assert n > 0 and z.countTrue == zeros and nz.countTrue == n - zeros, "active prefix mismatch"
    assert z.firstTrue == first and z.lastTrue == last
    assert part.ne(zero).countTrue == n - zeros
    assert part.lt(one).countTrue == zeros
    assert part.le(one).countTrue == zeros + ones
    assert part.gt(one).countTrue == n - zeros - ones
    assert part.ge(zero).all and part.ge(zero).countTrue == n
    assert both.countTrue == zeros + ones
    assert (z and nz).none and (z xor nz).all and (z or nz).any
    assert (not (z or nz)).none and (not (not z)).countTrue == zeros
    var found = 0
    for j in nz.trueLanes:
      assert j < n and xs[offset+j] != 0
      inc found
    assert found == n - zeros
    inc offset, n
  assert offset == xs.len

proc tails() =
  var data = default(array[131, byte])
  for i in 0 ..< data.len: data[i] = byte(i mod 3)
  for n in 0 .. data.len:
    let xs = data.toOpenArray(0, n-1)
    check(xs, Pack[1, byte])
    check(xs, Pack[3, byte])
    check(xs, U8x16)
    check(xs, U8x64)

proc view(xs: openArray[float32]; calls: var int): openArray[float32] =
  inc calls
  xs

proc domains() =
  var hits = default(ActiveMask[4])
  assert hits.none and hits.all and (not hits).none
  let x = [0'f32, 0'f32, 0'f32, 0'f32, 1'f32, 1'f32]
  var cursor = x.toOpenArray(0, 5)
  var count = 0
  for part in cursor.activePacks(F32x4):
    let mask = part.eq(F32x4.zero)
    if count == 0:
      assert mask.all
      hits = mask
      cursor = x.toOpenArray(4, 5)
    else:
      assert mask.none
      assert (mask or hits).countTrue == 2
      assert (hits xor mask).countTrue == 2
      assert (not (hits and mask)).countTrue == 2
    inc count
  assert count == 2
  var calls = 0
  var total = 0
  for part in view(x, calls).activePacks(F32x4):
    inc total, part.eq(F32x4.zero).countTrue
  assert calls == 1 and total == 4

tails()
domains()

# A module-level `active` binding in existing code must still name a mask.
let active = U8s.firstN(1)
assert (U8s.zero.eq(U8s.zero) and active).countTrue == 1
echo "active packs ok"
