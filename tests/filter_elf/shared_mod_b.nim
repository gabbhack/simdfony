## Helper module B for `shared.nim`: wraps `keepBytesImpl[byteNe]` with zero key.
import simdfony/[execution, byteTypes]
import simdfony/private/trusted/filter

func stripZeroB*(xs: var openArray[byte]): int {.noinline.} =
  keepBytesImpl[byteNe](autoSelect, xs, 0'u8)
