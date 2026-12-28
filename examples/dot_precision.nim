## Recover a small contribution between two large terms.
import std/[assertions, syncio]
import simdfony

let values = [16777216'f32, 1, -16777216]
let weights = [1'f32, 1, 1]

# At 2^24, the next larger float32 is two units away.
let ordered = dotOrdered(values, weights)
let wide = dotWide(values, weights)
assert ordered == 0'f32
assert wide == 1'f64
echo "Ordered: ", ordered, ", wide: ", wide
