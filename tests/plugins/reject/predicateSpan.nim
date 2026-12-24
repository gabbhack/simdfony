import simdfony/experimental
func observing(xs: var openArray[byte]): int {.simdFilter.} =
  for x in xs: keep x != xs[0]
