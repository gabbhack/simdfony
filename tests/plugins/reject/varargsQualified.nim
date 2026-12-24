import simdfony/multiversion
func total(xs: (system.varargs[int])): int {.simdKernel(byte, V).} = xs.len
