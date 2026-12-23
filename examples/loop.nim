import simdfony/multiversion, std/syncio

func affine*(xs: var openArray[float32]; gain, bias: float32) {.simdLoop.} =
  for i in 0 ..< xs.len:
    xs[i] = xs[i] * gain + bias

var samples = [1'f32, 2'f32, 3'f32]
affine(samples, 2'f32, 1'f32)
echo samples[2]
