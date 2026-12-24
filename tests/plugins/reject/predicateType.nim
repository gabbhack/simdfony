import simdfony/experimental
type byte = uint32
func incompatible(xs: var openArray[byte]): int {.simdFilter.} =
  for x in xs: keep x != 0'u8
