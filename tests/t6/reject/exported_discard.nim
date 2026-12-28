import simdfony/loops

simdLoop:
  func invalid(dst: var openArray[float32], _*: float32) =
    for i in 0 ..< dst.len:
      dst[i] = dst[i] + 1'f32
