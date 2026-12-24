import simdfony/multiversion
type openArray[T] = seq[T]
func twice(xs: var openArray[float32]) {.simdLoop.} =
  for i in 0 ..< xs.len: xs[i] = xs[i] + xs[i]
