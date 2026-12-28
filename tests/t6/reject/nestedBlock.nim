import simdfony/loops

block:
  simdLoop:
    proc inner(dst: var openArray[float32]; k: float32) =
      for i in 0 ..< dst.len:
        dst[i] = dst[i] * k
