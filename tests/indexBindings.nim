## Generic range iterators must not borrow the caller's integer ordering.
import simdfony/multiversion, std/assertions

func `<`(a, b: int): bool = false

type V = Pack[5, int32]
assert V.zero.eq(V.zero).countTrue == 5 and V.iota[4] == 4
let input = [3'i32, 7, 11, 13, 17]
let order = [2, 3, 4, 0, 1]
var dest = [99'i32, 99, 99, 99, 99]
assert dest.tryScatter(order, V.zero)
assert dest[0] == 0 and dest[4] == 0, "tryScatter silently skipped writes"
let a = V.load(input, 0)
dest.scatter(order, a)
assert dest[0] == 13 and dest[1] == 17 and dest[2] == 3 and dest[4] == 11
let b = V.gather(dest, order)
assert b[0] == 3 and b[4] == 17
assert a.reduceAdd == 51 and a.reduceMax == 17
assert (a + V.iota)[4] == 21 and a.gt(V.zero).countTrue == 5
let (part, count) = V.loadPart(input, 2)
assert count == 3 and part[0] == 11 and part[2] == 17 and part[3] == 0
dest.storePart(1, part, count)
assert dest[1] == 11 and dest[3] == 17 and dest[4] == 11
var sum = 0'i32
for x in a: sum = sum + x
assert sum == 51
for _, x in a: sum = sum - x
assert sum == 0
assert not dest.tryScatter([0, 1, 2, 3, -1], V.zero)
assert dest[0] == 13 and dest[3] == 17
let halves = Pack[3, float32].splat(1'f32).toHalfBits
assert halves[2] == 0x3c00'u16 and halves.fromHalfBits[2] == 1'f32

# Exercise both the native array loop and a fixed pack with a partial tail.
func scale(xs: var openArray[float32]; k: float32) {.simdLoop.} =
  for i in 0 ..< xs.len: xs[i] = xs[i] * k

var xs = [1'f32, 2'f32, 3'f32, 4'f32, 5'f32]
scale(xs, 2'f32)
assert xs[0] == 2'f32 and xs[4] == 10'f32, "simdLoop skipped lanes"
scale(xs, 3'f32, simd128)
assert xs[0] == 6'f32 and xs[4] == 30'f32, "capped simdLoop skipped lanes"

# A correct split alone does not establish that the suffix was copied back.
var bytes = [1'u8, 0, 2, 3, 4, 5]
var scratch = default(array[6, byte])
let split = simdPartition(Pack[3, byte], bytes, scratch, x): x.eq(Pack[3, byte].zero)
assert split == 1 and scratch[0] == 1 and scratch[4] == 5
assert bytes[0] == 0 and bytes[1] == 1 and bytes[2] == 2 and
  bytes[3] == 3 and bytes[4] == 4 and bytes[5] == 5, "partition lost its suffix"

assert reduceAddAs(int64, a) == 51, "wide sum skipped lanes"
assert Pack[5, byte].narrowSat(a)[4] == 17
for part in input.activePacks(V):
  assert part.reduceAdd == 51, "active sum skipped lanes"
