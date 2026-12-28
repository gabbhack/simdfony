import simdfony/loops
func blend(xs: var openArray[float32], k: float32) {.simdLoopWith(blend).} =
  for i in 0 ..< xs.len:
    xs[i] = xs[i] + k
