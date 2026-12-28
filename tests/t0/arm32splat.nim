## Compare F32x4.splat and store on the native and C arm64 backends.
import std/[syncio, assertions]
when defined(simdfonyV2):
  import simdfony/packs
else:
  import simdfony

proc checkSplat(dst: var openArray[float32]) {.noinline.} =
  let v = splat(F32x4, 3.25'f32)
  store(dst, 0, v)

proc main() =
  var a = default(array[4, float32])
  checkSplat(a)
  const wantBits = 0x40500000'u32
  var mismatches = 0
  for i in 0 ..< a.len:
    let gotBits = cast[uint32](a[i])
    if gotBits != wantBits:
      echo "arm32splat mismatch lane=",
        i, " got=", a[i], " gotBits=", gotBits, " wantBits=", wantBits
      mismatches += 1
  if mismatches != 0:
    failedAssertImpl("T0 arm32splat: F32x4.splat(3.25'f32) produced wrong lanes")
  echo "arm32splat ok"

main()
