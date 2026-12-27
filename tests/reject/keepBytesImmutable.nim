# EXPECT: cannot pass xs to var/out T parameter
## `keepBytes` requires a mutable `var openArray[byte]` buffer.
import simdfony/bytes

let xs = [1'u8, 2'u8, 3'u8, 4'u8]
discard keepBytes[byteNe](xs, 0'u8)
