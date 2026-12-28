## Strict mode WITH globals named simdfony_style_probe and probe_field MUST still
## detect ignoreStyle == false and reject `gain_val` (never spoof ignoreStyle!).
import simdfony/loops
const simdfony_style_probe* = 1
const probe_field* = 1
const gain_val* = 99.0'f32

func fill(dst: var openArray[float32], gainVal: float32) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = gain_val
