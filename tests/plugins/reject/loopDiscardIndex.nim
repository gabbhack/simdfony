import simdfony/multiversion
proc fill(xs: var openArray[float32]; k: float32) {.simdLoop.} =
  for _ in 0 ..< xs.len: xs[_] = k
