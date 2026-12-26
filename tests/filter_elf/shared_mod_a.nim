## Helper module A for `shared.nim`: wraps `keepBytesImpl[byteNe]` (like `removeByte`).
import simdfony/[execution, byteTypes]
import simdfony/private/trusted/filter

func stripKeyA*(xs: var openArray[byte]; k: byte): int {.noinline.} =
  keepBytesImpl[byteNe](autoSelect, xs, k)
