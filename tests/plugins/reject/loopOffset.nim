import simdfony/multiversion
simdLoop:
  func invalid(xs: var openArray[float32]; k: float32) =
    for i in 1 ..< xs.len:
      xs[i] = xs[i]
