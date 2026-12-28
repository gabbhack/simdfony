## ELF body-count client 2 (§7.6, §11.5): call ONLY `byteNe` -> exactly 1 hardware body (`sf_keep_ne`).
import std/[assertions, cmdline, syncio]
import simdfony/[execution, byte_types, bytes]

var data = default(array[130, byte])
for i in 0 ..< data.len:
  data[i] = byte(i)
let key = byte(paramCount())
let n = removeByte(data, key)
if n != 129:
  failedAssertImpl("expected 129")
echo "one ok: ", n
