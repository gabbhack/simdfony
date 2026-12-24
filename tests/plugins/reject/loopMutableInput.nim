import simdfony/multiversion
func twoOutputs(dst, src: var openArray[float32]) {.simdLoop.} =
  for i in 0 ..< dst.len: dst[i] = src[i]
