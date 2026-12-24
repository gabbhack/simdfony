## Only the dispatch wrapper needs to name a discarded argument. All the
## different ways of spelling a borrow must keep pointing into the caller.
import simdfony/multiversion, std/[assertions, syncio]

type
  Borrow = lent int
  Mutable = var int

func alias(xs: openArray[int]): Borrow {.simdKernel(byte, V).} = xs[0]
func brackets(xs: openArray[int]): lent[int] {.simdKernel(byte, V).} = xs[0]
func qualified(xs: openArray[int]): system.lent int {.simdKernel(byte, V).} = xs[0]
proc edit(xs: var openArray[int]): Mutable {.simdKernel(byte, V).} = xs[0]

simdKernel(float32, V):
  func bias(tmp, simdfonyIgnored: int; _: float32; _: int): int =
    tmp + simdfonyIgnored + lanes(V)

proc note(total: var int; _: int): void {.simdKernel(byte, V).} = inc total
func repeat(s: string; _: int): string {.simdKernel(byte, V).} = s & s

proc negate(xs: var openArray[float32]; _: float32) {.simdLoop.} =
  for i in 0 ..< xs.len: xs[i] = -xs[i]

simdLoop:
  func offset(xs: var openArray[float32]; _: float32; k: float32; _: float32) =
    for i in 0 ..< xs.len: xs[i] = xs[i] + k

var calls = 0
proc tick(calls: var int): int =
  inc calls
  calls

assert bias(6, 4, float32(tick(calls)), tick(calls), scalar) == 11
assert calls == 2
assert repeat("ab", tick(calls)) == "abab"
assert calls == 3
var total = 0
note(total, tick(calls))
assert total == 1 and calls == 4
var xs = [2'f32, 3'f32]
negate(xs, float32(tick(calls)))
offset(xs, float32(tick(calls)), 1'f32, float32(tick(calls)))
assert calls == 7 and xs[0] == -1'f32 and xs[1] == -2'f32
for level in scalar .. avx512:
  var data = [1, 2]
  edit(data, level) = 77
  assert data[0] == 77 and data[1] == 2
  assert alias(data, level) == 77
  assert qualified(data, level) == 77
  assert brackets(data, level) == 77
  negate(xs, 0'f32, level)
  offset(xs, 1'f32, 0'f32, 2'f32, level)
assert xs[0] == -1'f32 and xs[1] == -2'f32
echo "plugin signatures ok"
