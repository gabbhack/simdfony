import simdfony/experimental
func extra(xs: var openArray[byte]): int {.simdFilter.} =
  for x in xs:
    xs[0] = x
    keep x < 42'u8
