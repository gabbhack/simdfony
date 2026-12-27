## Strict mode MUST reject scalar `float_32` (requires ignoreStyle).
import simdfony/loops
func fill(dst: var openArray[float32]; k: float_32) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = k
