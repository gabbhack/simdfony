import simdfony/multiversion
simdKernel(float32, V):
  func first(): int = lanes(V)
  func second(): int = lanes(V)
