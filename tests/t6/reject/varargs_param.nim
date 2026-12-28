import simdfony/loops
func invalid(xs: var openArray[float32], k: varargs[float32]) {.simdLoop.} =
  for i in 0 ..< xs.len:
    xs[i] = xs[i]
