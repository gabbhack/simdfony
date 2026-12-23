import simdfony/multiversion, std/syncio

simdKernel(float32, V):
  func affine*(samples: var openArray[float32]; gain, bias: float32) =
    let scale = splat(V, gain)
    let offset = splat(V, bias)
    simdMap(V, samples, x):
      x * scale + offset

var samples = [1'f32, 2'f32, 3'f32]
affine(samples, 2'f32, 1'f32)
echo samples[2]  # 7.0
