import simdfony, std/[assertions, syncio]

proc testScatter() =
  var x = [9'i32, 8'i32, 7'i32, 6'i32]
  for bad in [low(int), -1, 4, high(int)]:
    assert not x.tryScatter([1, 2, 0, bad], I32x4.iota)
    assert x[0] == 9 and x[1] == 8 and x[2] == 7 and x[3] == 6
  assert not x.toOpenArray(0, -1).tryScatter([0, 0, 0, 0], I32x4.iota)
  assert x.tryScatter([0, 0, 1, 1], I32x4.iota)
  assert x[0] == 1 and x[1] == 3
  when sizeof(int) == 8:
    var overlap = [1, 2, 3, 0]
    assert overlap.tryScatter(overlap, I64x4.iota)
    assert overlap[0] == 3 and overlap[1] == 0 and overlap[2] == 1 and overlap[3] == 2

proc testAxpy() =
  var data = default(array[17, float32])
  for n in -1 .. 18:
    for first in -1 .. 18:
      for second in -1 .. 18:
        for i in 0 ..< data.len: data[i] = float32(i+1)
        let valid = first >= 0 and second >= 0 and n >= 0 and max(first,second)+n <= 17 and
          (first == second or abs(first-second) >= n)
        let ok = data.tryAxpyWithin(first, second, n, 2'f32)
        assert ok == valid
        for i in 0 ..< data.len:
          var target = i+1
          if valid and i >= first and i < first+n: target = target + 2*(second+i-first+1)
          assert data[i] == float32(target)
  for bad in [low(int), high(int)]:
    assert not data.tryAxpyWithin(0, bad, 1, 1'f32)
    assert not data.tryAxpyWithin(bad, 0, 1, 1'f32)
    assert not data.tryAxpyWithin(0, 0, bad, 1'f32)
  for i in 0 ..< data.len: assert data[i] == float32(i+1)
  assert data.toOpenArray(0, -1).tryAxpyWithin(0, 0, 0, 2'f32)

testScatter()
testAxpy()
echo "checked writes ok"
