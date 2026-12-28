import simdfony/loops
func invalid[T](xs: var openArray[float32]) {.simdLoop.} =
  for i in 0 ..< xs.len:
    xs[i] = xs[i]
