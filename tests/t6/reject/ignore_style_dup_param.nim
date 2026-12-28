{.feature: "ignoreStyle".}
import simdfony/loops
func invalid(dst: var openArray[float32], gainVal, gain_val: float32) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = gainVal
