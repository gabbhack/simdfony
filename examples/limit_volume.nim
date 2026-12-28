## Limit both peaks in a block and handle a short final block.
import std/[assertions, syncio]
import simdfony/[blocks, packs]

var track = [-1.25'f32, 0, 0.75, -0.5, 1.5]
let low = F32x4.splat(-1'f32)
let high = F32x4.splat(1'f32)
mapBlocks(F32x4, track, x):
  clamp(x, low, high)

assert track == [-1'f32, 0, 0.75, -0.5, 1]
echo "Peaks: ", track[0], ", ", track[4]
