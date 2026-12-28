## Mix a second track into the first at half gain.
import std/[assertions, syncio]
import simdfony

var mix = [0.25'f32, 0.5, -0.5, 0]
let voice = [0.5'f32, -1, 0, 0.5]
axpy(mix, voice, 0.5'f32)
assert mix == [0.5'f32, 0, -0.5, 0.25]

# Reject a short track without changing the mix.
let shortTrack = [1'f32, 1]
let accepted = tryAxpy(mix, shortTrack, 0.5'f32)
assert not accepted
assert mix == [0.5'f32, 0, -0.5, 0.25]
echo "Mix energy: ", dotOrdered(mix, mix)
