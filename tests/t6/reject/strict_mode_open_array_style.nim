## Strict mode MUST reject `open_array[float_32]` (requires ignoreStyle).
import simdfony/loops
func fill(dst: var open_array[float_32], k: float32) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = k
