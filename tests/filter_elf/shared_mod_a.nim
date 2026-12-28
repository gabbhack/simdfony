## Cross-module reuse of the public removeByteWith implementation.
import simdfony/[execution, byte_types, bytes]

func stripKeyA*(xs: var openArray[byte]; k: byte): int {.noinline.} =
  removeByteWith(autoSelect, xs, k)
