{.feature: "ignoreStyle".}
import simdfony/loops
func blend(dst: var openArray[float32]; k: float32) {.simdLoopWith(b_lend).} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i] + k
