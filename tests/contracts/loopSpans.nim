import simdfony/multiversion, std/[cmdline, syncio]

func blend(dst: var openArray[float32]; a, b: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< dst.len: dst[i] = a[i] + b[i]

var x, y = default(array[66, float32])
let action = paramStr(1)
case action
of "short": blend(x, x, y.toOpenArray(0, 64))
of "long": blend(x.toOpenArray(0, 64), y, x.toOpenArray(0, 64), scalar)
of "before": blend(x.toOpenArray(1, 65), y.toOpenArray(0, 64), x.toOpenArray(0, 64))
of "after": blend(x.toOpenArray(0, 64), x.toOpenArray(1, 65), y.toOpenArray(0, 64), avx512)
else: blend(x, x, y)
echo "finished"
