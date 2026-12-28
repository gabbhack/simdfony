# EXPECT: cannot pass y to var/out T parameter
## `axpy` requires a mutable `var openArray[float32]` destination.
import simdfony/f32

let y = [1'f32, 2'f32, 3'f32, 4'f32]
let x = [5'f32, 6'f32, 7'f32, 8'f32]
axpy(y, x, 2'f32)
