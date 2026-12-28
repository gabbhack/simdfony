import simdfony/loops

proc outer() =
  func inner(dst: var openArray[float32]; k: float32) {.simdLoopWith(innerWith).} =
    for i in 0 ..< dst.len:
      dst[i] = dst[i] * k
