import simdfony/multiversion
simdLoop:
  proc fill(_: var openArray[float32]; k: float32) =
    for i in 0 ..< _.len: _[i] = k
