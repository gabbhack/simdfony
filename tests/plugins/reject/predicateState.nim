import simdfony/experimental
let external = 128'u8
func captured(xs: var openArray[byte]): int {.simdFilter.} =
  for x in xs: keep x >= external
