## Apply a gain envelope to a track with a single annotated loop.
import std/[assertions, syncio]
import simdfony/loops

func fade(track: var openArray[float32], gain: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< track.len:
    track[i] = track[i] * gain[i]

var track = [1'f32, -1, 1, -1, 1]
let envelope = [1'f32, 0.75, 0.5, 0.25, 0]
fade(track, envelope)
assert track == [1'f32, -0.75, 0.5, -0.25, 0]
echo "Final sample: ", track[4]
