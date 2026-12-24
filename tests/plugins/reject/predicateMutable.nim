import simdfony/experimental
func mutable(xs: var openArray[byte]; key: var byte): int {.simdFilter.} =
  for x in xs: keep x == key
