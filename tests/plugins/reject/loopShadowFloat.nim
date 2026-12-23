import simdfony/multiversion
type float32 = system.int32
func twice(xs: var openArray[float32]) {.simdLoop.} =
  for i in 0 ..< xs.len: xs[i] = xs[i] + xs[i]
