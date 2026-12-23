import simdfony/multiversion
proc fill(xs: var openArray[float32]; _: float32) {.simdLoop.} =
  for i in 0 ..< xs.len: xs[i] = _
