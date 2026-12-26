## Dynamic contract-failure child client compiled with -d:release -d:noAssertions.
## Exercises every span validation failure path and priority order (§5.1):
## - length-mismatch (short, long, unused input, empty dst vs non-empty input)
## - span-overlap (before, after, unused input)
## - priority: input1 overlaps dst AND input2 has wrong length -> MUST fail with length-mismatch!
import simdfony/loops, simdfony/execution, std/[cmdline, syncio]

func blend(dst: var openArray[float32]; a, b: openArray[float32]) {.simdLoopWith(blendWith).} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] + b[i]

func ignoreSecond(dst: var openArray[float32]; unused: openArray[float32];
                  k: float32) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i] + k

var x, y = default(array[66, float32])
for i in 0 ..< x.len:
  x[i] = float32(i + 1)
  y[i] = float32(i + 100)

let action = paramStr(1)
case action
of "short":
  blend(x, x, y.toOpenArray(0, 64))
of "long":
  blendWith(reference, x.toOpenArray(0, 64), y, x.toOpenArray(0, 64))
of "empty-mismatch":
  blend(x.toOpenArray(0, -1), y.toOpenArray(0, 0), y.toOpenArray(0, 0))
of "unused-len":
  ignoreSecond(x, y.toOpenArray(0, 64), 1'f32)
of "priority-len-before-overlap":
  # a overlaps dst (same len 65), b has wrong len (64): MUST report length-mismatch!
  blend(x.toOpenArray(1, 65), x.toOpenArray(0, 64), y.toOpenArray(0, 63))
of "overlap-before":
  blend(x.toOpenArray(1, 65), y.toOpenArray(0, 64), x.toOpenArray(0, 64))
of "overlap-after":
  blendWith(max512, x.toOpenArray(0, 64), x.toOpenArray(1, 65), y.toOpenArray(0, 64))
of "unused-overlap":
  ignoreSecond(x.toOpenArray(0, 64), x.toOpenArray(1, 65), 1'f32)
else:
  blend(x, x, y)
echo "finished"
