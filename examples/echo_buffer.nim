## Add a quieter copy of a sound to a later part of the same buffer.
import std/[assertions, syncio]
import simdfony

var audio = [1'f32, -0.5, 0.25, 0, 0, 0, 0, 0]
let added = tryAxpyWithin(audio, 4, 0, 4, 0.5'f32)
assert added
assert audio == [1'f32, -0.5, 0.25, 0, 0.5, -0.25, 0.125, 0]

# Moving the echo one sample earlier would overlap the source.
let before = audio
let overlap = tryAxpyWithin(audio, 3, 0, 4, 0.5'f32)
assert not overlap and audio == before
echo "Echo starts at ", audio[4]
