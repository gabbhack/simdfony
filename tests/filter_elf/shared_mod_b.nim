## Cross-module reuse of the public keepBytesWith implementation.
import simdfony/[execution, byte_types, bytes]

func stripZeroB*(xs: var openArray[byte]): int {.noinline.} =
  keepBytesWith[byteNe](autoSelect, xs, 0'u8)
