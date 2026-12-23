import simdfony/multiversion
simdLoop:
  func invalid(xs: var openArray[float32]; k: float32) =
    for i in 0 ..< xs.len:
      xs[i] = abs(xs[i])
