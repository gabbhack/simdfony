## Hostile overloads in a *client* module must not change lane semantics.
import simdfony, std/[assertions, syncio]

func `<`(a, b: byte): bool = system.`<`(cast[int8](a), cast[int8](b))
func `<=`(a, b: byte): bool = system.`<=`(cast[int8](a), cast[int8](b))
func `==`(a, b: byte): bool = system.`==`(a or 32'u8, b or 32'u8)
func `not`(a: byte): byte = 0
func `xor`(a, b: uint64): uint64 = 0'u64
func `shr`(a: byte; n: int): byte = 0
func abs(x: float32): float32 = 52'f32
func sqrt(x: float32): float32 = 52'f32
func `+`(x, y: float32): float32 = 52'f32
func integral[M](x: float32; mode: M): float32 = 52'f32
func integral[M](x: float64; mode: M): float64 = 52.0
func roundedProduct(x, y: float32): float32 = 52'f32
func `[]`(x: array[4, float32]; i: int): float32 = 12'f32

# Instantiate from this scope, not from already-bound library code.
template verify(V: untyped) {.untyped.} =
  block:
    let a = splat(V, 200'u8)
    let b = splat(V, 100'u8)
    assert int(satAdd(a, b)[0]) == 255
    assert int(satSub(a, b)[0]) == 100
    assert int(min(a, b)[0]) == 100 and int(max(a, b)[0]) == 200
    assert int(reduceMin(a)) == 200
    assert not any(lt(a, b)) and not any(le(a, b))
    assert all(gt(a, b)) and all(ge(a, b))
    assert none(eq(splat(V, 65'u8), splat(V, 97'u8)))
    assert all(ne(splat(V, 65'u8), splat(V, 97'u8)))
    assert int((not a)[0]) == 55 and int((a shr 2)[0]) == 50
    var bytes = default(array[32, byte])
    for i in 0 .. 31: bytes[i] = 65'u8
    assert countByte(V, bytes, 97'u8) == 0
    assert findByte(V, bytes, 97'u8) == -1

# Even a local range iterator must not shorten internal pack loops.
iterator `..<`(lo, hi: int): int = yield lo
verify(Pack[3, byte])
verify(Pack[7, byte])
verify(Pack[15, byte])
verify(U8x16)
verify(U8x32)
let f = splat(F32x4, 4'f32)
assert (-f)[3] == -4'f32 and abs(-f)[3] == 4'f32
assert sqrt(f)[3] == 2'f32 and reduceAdd(f) == 16'f32
assert mulAddSeparate(f, f, f)[3] == 20'f32
let h = splat(F32x4, 1.75'f32)
let d = splat(F64x2, 1.75)
assert floor(h)[3] == 1'f32 and ceil(h)[3] == 2'f32 and round(h)[3] == 2'f32
assert floor(d)[1] == 1.0 and ceil(d)[1] == 2.0 and round(d)[1] == 2.0

# Client operators, range iterators and indexing must not bind in the iterator.
var sum = 0'f32
for lane in f: sum = system.`+`(sum, lane)
assert sum == 16'f32
var covered = 0
for _, v, active in [1'u8, 2'u8, 3'u8, 4'u8].packs(Pack[3, byte]):
  for i in active.trueLanes: inc covered, int(v[i])
assert covered == 10
echo "lane bindings ok"
