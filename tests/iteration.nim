import simdfony, std/[assertions, syncio]

proc checkMasks() =
  # Includes empty and dense masks. Bits beyond the width do not escape.
  for bits in 0 .. 65535:
    let m = U8x16.fromBitMask(0xffffffffffff0000'u64 or uint64(bits))
    var seen = 0'u64
    var prev = -1
    for i in m.trueLanes:
      assert i > prev and i < 16
      prev = i
      seen = seen or (1'u64 shl i)
    assert seen == uint64(bits)
  var sum = 0
  for i in U8x64.fromBitMask(0x8000000000000001'u64).trueLanes:
    inc sum, i
  assert sum == 63

proc checkValues() =
  let v = U8x16.iota
  var sum = 0
  for lane in v: inc sum, int(lane)
  assert v.len == 16 and sum == 120
  var count = 0
  for i, lane in v:
    assert i == count and int(lane) == i
    inc count
  assert count == v.len

proc check[N: static[int]](xs: openArray[byte]; V: typedesc[Pack[N, byte]]) =
  var full = 0
  for offset, v in xs.fullPacks(V):
    assert offset == full and v.len == N
    for i, lane in v: assert lane == xs[offset+i]
    inc full, N
  assert full == xs.len - xs.len mod N, "missing full pack"

  var covered = 0
  var zeros = 0
  for offset, v, active in xs.packs(V):
    assert offset == covered
    let n = min(N, xs.len - offset)
    assert n > 0 and active.countTrue == n
    for i, lane in v:
      assert active[i] == (i < n)
      if i < n: assert lane == xs[offset+i]
      else: assert lane == 0'u8
    for i in (v.eq(V.zero) and active).trueLanes:
      assert offset+i < xs.len and xs[offset+i] == 0'u8
      inc zeros
    inc covered, n
  assert covered == xs.len
  var expected = 0
  for b in xs:
    if b == 0'u8: inc expected
  assert zeros == expected

proc slices() =
  var input = default(array[274, byte])
  for i in 0 ..< input.len: input[i] = byte(i mod 71)
  for offset in 0 .. 16:
    for n in 0 .. 257:
      let xs = input.toOpenArray(offset, offset+n-1)
      check(xs, Pack[1, byte])
      check(xs, Pack[3, byte])
      check(xs, U8x16)
      check(xs, U8x32)
      check(xs, U8x64)

proc view(xs: openArray[float32]; calls: var int): openArray[float32] =
  inc calls
  xs

proc expressions() =
  # Non-byte offsets count elements. A side-effecting span is evaluated once.
  let xs = [1'f32, 2'f32, 3'f32, 4'f32, 5'f32, 6'f32, 7'f32, 8'f32, 9'f32]
  var calls = 0
  var sum = 0'f32
  for part in view(xs, calls).packs(F32x4):
    assert part.value[0] == xs[part.offset]
    sum = sum + part.value.reduceAdd
  assert sum == 45'f32 and calls == 1
  for part in view(xs, calls).fullPacks(F32x4):
    assert part.value[0] == xs[part.offset]
    sum = sum - part.value.reduceAdd
  assert sum == 9'f32 and calls == 2

proc rebinding() =
  # Advance the caller's view without invalidating the original storage.
  var xs = [1'u8, 2'u8, 3'u8, 4'u8, 5'u8, 6'u8, 7'u8]
  var cursor = xs.toOpenArray(0, 6)
  var seen = 0
  for offset, v, active in cursor.packs(Pack[3, byte]):
    assert offset == seen and active.countTrue == min(3, xs.len - seen)
    for i in active.trueLanes:
      assert v[i] == xs[seen]
      inc seen
    cursor = xs.toOpenArray(seen, 6)
  assert seen == 7 and cursor.len == 0

  cursor = xs.toOpenArray(0, 6)
  seen = 0
  for offset, v in cursor.fullPacks(Pack[3, byte]):
    assert offset == seen
    for lane in v:
      assert lane == xs[seen]
      inc seen
    cursor = xs.toOpenArray(seen, 6)
  assert seen == 6 and cursor.len == 1

proc controlFlow() =
  # Skipping the first pack must advance; breaking in the second must not
  # resume at the tail. Test both direct and destructured tuple access.
  let xs = [1'u8, 2'u8, 3'u8, 4'u8, 5'u8, 6'u8, 7'u8]
  var visited = 0
  for offset, v, active in xs.packs(Pack[3, byte]):
    inc visited
    assert visited <= 2 and offset == (visited - 1) * 3
    assert active.all and v[0] == xs[offset]
    if offset == 0: continue
    break
  assert visited == 2
  var total = 0
  for part in xs.fullPacks(Pack[3, byte]):
    if part.offset == 0: continue
    inc total, int(part.value.reduceAdd)
  assert total == 15
  var first = -1
  for i in U8x64.fromBitMask(0x8000000000000001'u64).trueLanes:
    if i == 0: continue
    first = i
    break
  assert first == 63

checkMasks()
checkValues()
slices()
expressions()
rebinding()
controlFlow()

proc snapshot[N: static[int]; T: Lane](V: typedesc[Pack[N, T]]) =
  var current = V.iota
  var seen = 0
  for lane in current:
    current = V.zero
    assert int(lane) == seen
    inc seen
  assert seen == N
  current = V.iota
  seen = 0
  for i, lane in current:
    current = V.zero
    assert i == seen and int(lane) == i
    inc seen
  assert seen == N

snapshot(U8x16)
snapshot(Pack[64, float64])
echo "iteration ok"
