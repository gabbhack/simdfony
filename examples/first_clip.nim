## Find the first sample outside the closed interval [-1, 1].
import std/[assertions, syncio]
import simdfony/[blocks, packs]

let samples = [-1'f32, 0, 0.5, 1, -0.25, -1.125, 1.25]
let lo = F32x4.splat(-1'f32)
let hi = F32x4.splat(1'f32)
let first = findBlocks(F32x4, samples, x):
  x.lt(lo) or x.gt(hi)

assert first == 5
echo "Clipping at sample ", first
