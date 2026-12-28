import simdfony/loops
func blend(xs: var openArray[float32], exec: float32) {.simdLoopWith(blendWith).} =
  for i in 0 ..< xs.len:
    xs[i] = xs[i] + exec
