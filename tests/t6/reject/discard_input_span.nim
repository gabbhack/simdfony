import simdfony/loops
func f(dst: var openArray[float32], _: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i]
