import simdfony, std/[assertions, options, syncio]

proc checkGather() =
  let xs = [4'i32, 7'i32, 9'i32]
  let gathered = I32x4.tryGather(xs, [2,0,2,1])
  assert gathered.isSome and gathered.get[0] == 9 and gathered.get[1] == 4 and gathered.get[2] == 9 and gathered.get[3] == 7
  for i in [low(int), -1, 3, high(int)]:
    assert I32x4.tryGather(xs, [2,0,2,i]).isNone
  assert I32x4.tryGather(xs.toOpenArray(0,-1), [0,0,0,0]).isNone
  let values = [1'f32, 2'f32]
  assert F32x4.tryGather(values, [1,1,1,1]).get[3] == 2'f32

proc plans() =
  let row = [7'i32, 8'i32, 9'i32]
  var indices = [2, 1, 0, 2]
  let plan = prepareGather(indices).get
  indices[2] = -1
  assert prepareGather(indices).isNone
  assert prepareGather([low(int)]).isNone
  assert row.tryGather(prepareGather([high(int)]).get).isNone
  let gathered = row.gather(plan)
  assert gathered[0] == 9 and gathered[2] == 7 and gathered[3] == 9
  let other = [1'f32, 2'f32, 3'f32, 4'f32]
  assert other.tryGather(plan).get[1] == 2'f32
  assert row.toOpenArray(0, 1).tryGather(plan).isNone
  let zeros = default(GatherPlan[3])
  assert row.tryGather(zeros).get[2] == 7
  assert row.toOpenArray(0, -1).tryGather(zeros).isNone

proc bounds[N: static[int]](V: typedesc[Pack[N, byte]]) =
  var data = default(array[66, byte])
  for n in 0 .. data.len:
    for i in [low(int), -1, 0, n-N, n-N+1, n, high(int)]:
      for j in 0 ..< data.len: data[j] = byte(128 + j)
      let ok = i >= 0 and i <= n - N
      let got = V.tryLoad(data.toOpenArray(0,n-1), i)
      assert got.isSome == ok
      if ok:
        let loaded = got.get
        for j in 0 ..< N:
          assert loaded[j] == data[i+j], "wrong tryLoad offset"
      let written = data.toOpenArray(0,n-1).tryStore(i, V.iota)
      assert written == ok
      for j in 0 ..< data.len:
        if ok and j >= i and j < i+N:
          assert data[j] == byte(j-i), "wrong tryStore value"
        else:
          assert data[j] == byte(128+j), "tryStore modified a guard byte"

checkGather()
plans()
bounds(Pack[1, byte]); bounds(Pack[3, byte]); bounds(U8x64)
echo "checked reads ok"
