import simdfony/multiversion
func shifted(dst: var openArray[float32]; src: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< dst.len: dst[i] = src[i+1]
