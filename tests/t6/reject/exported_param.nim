import simdfony/loops

proc invalid(dst: var openArray[float32]; k*: float32) {.simdLoopWith(invalidWith).} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i] * k
