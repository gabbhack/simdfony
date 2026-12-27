import simdfony/loops
const gain_val = 99'f32
func invalid(dst: var openArray[float32]; gainVal: float32) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = gain_val
