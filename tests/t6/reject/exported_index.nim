import simdfony/loops

func invalid*(dst: var openArray[float32]) {.simdLoop.} =
  for i* in 0 ..< dst.len:
    dst[i] = dst[i] + 1'f32
