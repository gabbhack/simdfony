## T0 compiler regression client (§3.3).
## Tests `d[i] = a[i] * b[i] + c[i]` through `{.simdLoop.}`.
## Works with both V1 (`--path:src`, simdfony/multiversion) and
## V2 (`--path:src -d:simdfonyV2`, simdfony/loops).
## On unmodified NEXT (c50870a1) with `nimony n -d:release` (auto native amd64),
## compilation fails in Nifasm with:
##   Operation 'cmp' requires compatible types, got (i 64) and (ptr (f 32))
import std/[syncio, assertions]
when defined(simdfonyV2):
  import simdfony/loops
else:
  import simdfony/multiversion

func mul3Loop(d: var openArray[float32]; a, b, c: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< d.len:
    d[i] = a[i] * b[i] + c[i]

proc main() =
  var x, y, z, d = default(array[32, float32])
  x[0] = 2'f32
  y[0] = 3'f32
  z[0] = 1'f32
  mul3Loop(d, x, y, z)
  if d[0] != 7.0'f32:
    echo "mul3_simdloop mismatch d[0]=", d[0]
    failedAssertImpl("T0 mul3_simdloop: expected 7.0 at d[0]")
  for i in 1 ..< d.len:
    if d[i] != 0.0'f32:
      echo "mul3_simdloop mismatch d[", i, "]=", d[i]
      failedAssertImpl("T0 mul3_simdloop: expected 0.0")
  echo d[0]

main()
