## ELF body-count client 4 (§7.6, §11.5): 3 modules call `byteNe` -> STILL exactly 1 hardware body!
import std/[assertions, cmdline, syncio]
import simdfony/[execution, byteTypes]
import simdfony/private/trusted/filter
import shared_mod_a, shared_mod_b

proc refill(data: var array[130, byte]) =
  for i in 0 ..< data.len: data[i] = byte(i)

var data = default(array[130, byte])
let key = byte(paramCount())

refill(data); let a = stripKeyA(data, key)
refill(data); let b = stripZeroB(data)
refill(data); let c = keepBytesImpl[byteNe](autoSelect, data, key)

if a != 129 or b != 129 or c != 129:
  failedAssertImpl("unexpected shared lengths")
echo "shared ok: ", a, ",", b, ",", c
