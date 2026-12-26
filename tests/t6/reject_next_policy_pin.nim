## Regression client for PIN safety of `simdfonyNextAmd64Policy` (§3.0).
## On PIN (e5cbbd77), `constant` (`x[i] = 3.25'f32`) must NEVER compile with
## `-d:simdfonyNextAmd64Policy` (which would otherwise mis-broadcast 3.25 as 0.0).
## Without the NEXT policy flag (or with `-d:simdfonyProfilePin`), it compiles
## cleanly on PIN and produces exact 3.25 values.
import simdfony/loops, std/[assertions, syncio]

func constant*(dst: var openArray[float32]) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = 3.25'f32

var a = default(array[17, float32])
constant(a)
for i in 0 ..< a.len:
  assert a[i] == 3.25'f32
echo "constant 3.25 ok"
