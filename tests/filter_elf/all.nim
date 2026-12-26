## ELF body-count client 3 (§7.6, §11.5): call all 6 ops -> 6 hardware bodies (0 under -d:simdfonyScalar).
import std/[assertions, cmdline, syncio]
import simdfony/[execution, byteTypes]
import simdfony/private/trusted/filter

proc refill(data: var array[130, byte]) =
  for i in 0 ..< data.len: data[i] = byte(i)

var data = default(array[130, byte])
let key = byte(paramCount())

refill(data); let nEq = keepBytesImpl[byteEq](autoSelect, data, key)
refill(data); let nNe = keepBytesImpl[byteNe](autoSelect, data, key)
refill(data); let nLt = keepBytesImpl[byteLt](autoSelect, data, key)
refill(data); let nLe = keepBytesImpl[byteLe](autoSelect, data, key)
refill(data); let nGt = keepBytesImpl[byteGt](autoSelect, data, key)
refill(data); let nGe = keepBytesImpl[byteGe](autoSelect, data, key)

if nEq != 1 or nNe != 129 or nLt != 0 or nLe != 1 or nGt != 129 or nGe != 130:
  failedAssertImpl("unexpected lengths")
echo "all ok: ", nEq, ",", nNe, ",", nLt, ",", nLe, ",", nGt, ",", nGe
