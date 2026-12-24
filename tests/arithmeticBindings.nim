## The pin shares generic float `+=` instances across modules. When the
## client sorts before the kernel, its `+` can win even in another module.
import simdfony, simdfony/dispatch, std/[assertions, syncio]

func `+`(x, y: float32): float32 = -111'f32

var client = 0'f32
client += 1'f32
let a = [2'f32, 2'f32, 2'f32, 2'f32]
let b = [3'f32, 3'f32, 3'f32, 3'f32]
assert dot(Pack[3, float32], a, b) == 24'f32

# Leave one element after all the common native and dispatch widths.
var xs, ys = default(array[17, float32])
for i in 0 ..< xs.len:
  xs[i] = 2'f32
  ys[i] = 3'f32
assert dot(xs, ys) == 102'f32
for level in scalar .. avx512: assert dot(level, xs, ys) == 102'f32
echo "dot bindings ok"
