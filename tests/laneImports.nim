# Importing vectors alongside either facade must not make Lane ambiguous.
import simdfony, simdfony/vectors
import deps/multiLane, std/assertions

func laneValue[T: simdfony.Lane](x: T): T =
  vectors.Pack[1, T].splat(x)[0]

assert laneValue(1'u8) == 1'u8
assert multiLaneValue(2'f32) == 2'f32
