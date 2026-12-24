import simdfony, std/[assertions, syncio]
proc check[N: static[int]](V: typedesc[Pack[N,byte]]) =
  var data = default(array[269, byte])
  for shift in 0 .. 3:
    for n in 0 .. 257:
      for key in [0'u8, 1'u8, 9'u8, 255'u8]:
        var expected = default(array[269, byte])
        var found = default(array[269, int])
        var matches, kept = 0
        for i in 0 ..< data.len: data[i] = 250'u8
        for i in 0 ..< n:
          let x = byte((i*3 + i div 11) mod 10)
          data[shift+i] = x
          if x == key: found[matches] = i; inc matches
          else: expected[kept] = x; inc kept
        var seen = 0
        for pos in data.toOpenArray(shift,shift+n-1).positionsOf(V, key):
          assert seen < matches and pos == found[seen]
          inc seen
        assert seen == matches
        when N == 64:
          var auto = data
          assert auto.toOpenArray(shift,shift+n-1).removeByte(key) == kept
          for i in 0 ..< kept: assert auto[shift+i] == expected[i]
          if shift > 0: assert auto[shift-1] == 250'u8
          assert auto[shift+n] == 250'u8
        let actual = data.toOpenArray(shift,shift+n-1).removeByte(V,key)
        assert actual == kept
        for i in 0 ..< kept: assert data[shift+i] == expected[i]
        if shift > 0: assert data[shift-1] == 250'u8
        assert data[shift+n] == 250'u8

proc predicates() =
  let source = [1'u8, 0, 3, 0, 5, 6, 7]
  type V = Pack[3, byte]
  for n in 0 .. source.len:
    var data = source
    let xs = source.toOpenArray(0,n-1)
    let count = simdCountIf(V, xs, x): x.eq(V.zero)
    let found = simdFindIf(V, xs, x): x.eq(V.zero)
    let anyZero = simdAnyIt(V, xs, x): x.eq(V.zero)
    let allPositive = simdAllIt(V, xs, x): x.gt(V.zero)
    let zeros = simdReduce(V, xs, 0, sum, part): sum + part.eq(V.zero).countTrue
    assert count == int(n >= 2) + int(n >= 4) and count == zeros
    assert found == (if n < 2: -1 else: 1)
    assert anyZero == (n >= 2) and allPositive == (n < 2)
    var scratch = default(array[7, byte])
    var copy = source
    let kept = simdKeepIf(V, copy.toOpenArray(0,n-1), x): x.ne(V.zero)
    assert kept == n - zeros
    let k = simdPartition(V, data.toOpenArray(0,n-1), scratch, x): x.ne(V.zero)
    assert k == n - zeros
    var seen = 0
    for x in xs:
      if x != 0:
        assert data[seen] == x
        inc seen
    for i in k ..< n: assert data[i] == 0
    simdMapInto(V, data.toOpenArray(0,n-1), xs, x): x + x
    for i in 0 ..< n: assert data[i] == source[i] * 2
    for i in n ..< data.len: assert data[i] == source[i]

predicates()

# Mix empty, full and partial masks after a non-aligned write cursor.
for key in [0'u8, 177'u8, 255'u8]:
  var mixed = default(array[321, byte])
  var expected = mixed
  var written = 0
  for i in 0 ..< mixed.len:
    let v = if i div 64 == 1 or i mod 127 == 0: key else: byte(i mod 120 + 1)
    mixed[i] = v
    if v != key:
      expected[written] = v
      inc written
  assert mixed.removeByte(key) == written
  for i in 0 ..< written: assert mixed[i] == expected[i]

check(Pack[1,byte]); check(Pack[3,byte]); check(U8x16); check(U8x32); check(U8x64)

proc tracked(xs: var openArray[byte]; seen: var int): var openArray[byte] =
  inc seen
  xs

proc control() =
  var x = [1'u8, 2, 1, 0, 0, 3, 0]
  var views, calls = 0
  let first = simdFindIf(Pack[3, byte], tracked(x, views), value):
    inc calls
    value.ne(Pack[3, byte].zero)
  assert first == 0 and views == 1 and calls == 1
  var visited = 0
  for i in x.positionsOf(0'u8):
    inc visited
    if i == 3: continue
    assert i == 4
    break
  assert visited == 2
  let kept = simdKeepIf(Pack[3, byte], tracked(x, views), value):
    inc calls
    value.eq(Pack[3, byte].zero)
  assert kept == 3 and views == 2 and calls == 4
  for i in 0 ..< kept: assert x[i] == 0
  var nums = [-2'f32, 0'f32, 1'f32, 3'f32, -1'f32]
  let k = simdKeepIf(F32x4, nums, v):
    v.ge(F32x4.splat(-1'f32)) and v.le(F32x4.splat(1'f32))
  assert k == 3 and nums[0] == 0 and nums[1] == 1 and nums[2] == -1
control()

# Pinned Nimony checks the bodies of generic clients before instantiation.
proc genericClient[N: static[int]](V: typedesc[Pack[N, byte]]; xs: var openArray[byte]) =
  var scratch = default(array[8, byte])
  simdMapInto(V, scratch, xs, x): x + V.zero
  let n = simdCountIf(V, xs, x): x.eq(V.zero)
  let k = simdKeepIf(V, xs, x): x.ne(V.zero)
  assert k + n == xs.len
  let split = simdPartition(V, scratch, xs, x): x.gt(V.zero)
  assert split == k
  for i in 0 ..< k: assert scratch[i] == byte(i+1)

var input = [1'u8, 0, 2, 0, 3, 0, 4, 5]
genericClient(Pack[3, byte], input)

proc distinctPartition() =
  var data = [5'u8, 1, 7, 2, 6, 3, 4]
  var scratch = default(array[8, byte])
  let expected = [1'u8, 2, 3, 5, 7, 6, 4]
  var inputs, outputs = 0
  let split = simdPartition(Pack[3, byte], tracked(data, inputs), tracked(scratch, outputs), v):
    v.lt(Pack[3, byte].splat(4'u8))
  assert inputs == 1 and outputs == 1 and split == 3
  for i in 0 ..< data.len: assert data[i] == expected[i], "unstable partition"
  var dst = default(array[7, byte])
  simdMapInto(Pack[3, byte], tracked(dst, outputs), tracked(data, inputs), v): v + v
  assert inputs == 2 and outputs == 2
  for i in 0 ..< dst.len: assert dst[i] == expected[i] * 2

distinctPartition()
echo "collections ok"
