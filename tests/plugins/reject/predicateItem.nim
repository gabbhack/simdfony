import simdfony/experimental
func shadowed(xs: var openArray[byte]; key: byte): int {.simdFilter.} =
  for key in xs: keep key != key
