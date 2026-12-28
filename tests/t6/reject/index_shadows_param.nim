import simdfony/loops
simdLoop:
  func invalid(xs: var openArray[float32]; k: float32) =
    for k in 0 ..< xs.len:
      xs[k] = xs[k]
