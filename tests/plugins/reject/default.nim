import simdfony/multiversion
simdKernel(uint32, V):
  func invalid(n: int = 0): int = lanes(V) + n
