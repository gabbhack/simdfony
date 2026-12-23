import simdfony/multiversion
type openArray[T] = array[5, int32]
func twice(xs: var openArray[float32]) {.simdLoop.} =
  for i in 0 ..< xs.len: xs[i] = xs[i] + xs[i]
