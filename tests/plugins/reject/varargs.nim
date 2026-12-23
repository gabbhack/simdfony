import simdfony/multiversion
simdKernel(byte, V):
  func count(xs: varargs[SimdLevel]): int = xs.len
