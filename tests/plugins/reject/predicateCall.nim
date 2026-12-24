import simdfony/experimental
func good(x: byte): bool = x <= 100
func unsafePredicate(xs: var openArray[byte]): int {.simdFilter.} =
  for x in xs: keep good(x)
