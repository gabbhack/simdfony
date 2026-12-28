## Swap the left and right channels of four stereo frames.
import std/[assertions, syncio]
import simdfony/packs

let frames = [1'f32, 0, 0.5, -0.5, 0, -1, 0.25, -0.25]
let (left, right) = F32x4.loadInterleaved(frames, 0)
var swapped: array[8, float32]
swapped.storeInterleaved(0, right, left)

assert swapped == [0'f32, 1, -0.5, 0.5, -1, 0, -0.25, 0.25]
echo "First frame: ", swapped[0], ", ", swapped[1]
