{.feature: "ignoreStyle".}
import simdfony/loops
func invalid(dst: var openArray[float32]; someVal: float32) {.simdLoop.} =
  for some_val in 0 ..< dst.len:
    dst[some_val] = someVal
