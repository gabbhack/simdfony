## ELF body-count client 3 (§7.6, §11.5): call all 6 ops -> 6 hardware bodies (0 under -d:simdfonyScalar).
import std/[assertions, cmdline, syncio]
import simdfony/[execution, byte_types, bytes]

proc refill(data: var array[130, byte]) =
  for i in 0 ..< data.len: data[i] = byte(i)

var data = default(array[130, byte])
let key = byte(paramCount())

refill(data); let nEq = keepBytes[byteEq](data, key)
refill(data); let nNe = keepBytes[byteNe](data, key)
refill(data); let nLt = keepBytes[byteLt](data, key)
refill(data); let nLe = keepBytes[byteLe](data, key)
refill(data); let nGt = keepBytes[byteGt](data, key)
refill(data); let nGe = keepBytes[byteGe](data, key)

if nEq != 1 or nNe != 129 or nLt != 0 or nLe != 1 or nGt != 129 or nGe != 130:
  failedAssertImpl("unexpected lengths")
echo "all ok: ", nEq, ",", nNe, ",", nLt, ",", nLe, ",", nGt, ",", nGe
