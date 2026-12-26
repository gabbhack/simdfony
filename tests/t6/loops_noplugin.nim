## Importing simdfony/loops and writing an ordinary unannotated func must NOT
## invoke the simdLoop plugin transformation on that func.
import simdfony/loops, std/[assertions, syncio]

# Deliberately uses a grammar invalid for simdLoop (call + return value + offset start).
# If the plugin ran without annotation, this would fail to compile!
func ordinary(x: var openArray[float32]): int =
  for i in 1 ..< x.len:
    x[i] = x[i] + 1.0
  x.len

var data = [1'f32, 2, 3]
assert ordinary(data) == 3
assert data[0] == 1'f32 and data[1] == 3'f32 and data[2] == 4'f32
echo "no-plugin import ok"
