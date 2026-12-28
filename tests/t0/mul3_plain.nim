## T0 compiler regression client (§3.3 / docs/nimony-x64-cmp.ru.md).
## Standalone (no Simdfony dependency): three read-only float32 openArray inputs
## written to a fourth openArray (`d[i] = a[i] * b[i] + c[i]`).
## On unmodified NEXT (c50870a1) with `nimony n -d:release` (baseline and V3),
## compilation fails in Nifasm with:
##   Operation 'cmp' requires compatible types, got (i 64) and (ptr (f 32))
import std/[syncio, assertions]

func plain(d: var openArray[float32], a, b, c: openArray[float32]) {.noinline.} =
  for i in 0 ..< d.len:
    d[i] = a[i] * b[i] + c[i]

proc main() =
  var x, y, z, d = default(array[32, float32])
  x[0] = 2'f32
  y[0] = 3'f32
  z[0] = 1'f32
  plain(d, x, y, z)
  if d[0] != 7.0'f32:
    echo "mul3_plain mismatch d[0]=", d[0]
    failedAssertImpl("T0 mul3_plain: expected 7.0 at d[0]")
  for i in 1 ..< d.len:
    if d[i] != 0.0'f32:
      echo "mul3_plain mismatch d[", i, "]=", d[i]
      failedAssertImpl("T0 mul3_plain: expected 0.0")
  echo d[0]

main()
