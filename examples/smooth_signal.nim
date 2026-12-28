## Smooth a signal with a five-tap filter.
import std/[assertions, syncio]
import simdfony/[fixed, packs]

let samples = [0'f32, 0, 1, 0, 0, 0, 0]
let weights = [0.0625'f32, 0.25, 0.375, 0.25, 0.0625]
var filtered: array[3, float32]
for i in 0 ..< filtered.len:
  let window = samples.toOpenArray(i, i + weights.len - 1)
  filtered[i] = F32x4.dot(window, weights)

assert filtered == [0.375'f32, 0.25, 0.0625]
echo "First window: ", filtered[0]
