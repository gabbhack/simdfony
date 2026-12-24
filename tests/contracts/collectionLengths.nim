import simdfony, std/[syncio, cmdline]

# Keep lengths dynamic. A later store failure must not pass for an entry check.
proc check(xs, other: var openArray[byte]; partition: bool) {.noinline.} =
  type V = Pack[3, byte]
  if partition:
    let n = simdPartition(V, xs, other, v):
      echo "callback"
      v.ne(V.zero)
    echo n
  else:
    simdMapInto(V, other, xs, v):
      echo "callback"
      v + v
  echo "finished"

var xs = [1'u8, 2, 3, 4, 5]
var buffer = default(array[6, byte])
let last = case paramStr(2)
  of "short": 2
  of "long": 5
  else: 4
check(xs, buffer.toOpenArray(0, last), paramStr(1) == "partition")
