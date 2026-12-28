import simdfony/loops
func invalid(xs: var openArray[float32]) {.simdLoop, noinline.} =
  for i in 0 ..< xs.len:
    xs[i] = xs[i] + 1'f32
