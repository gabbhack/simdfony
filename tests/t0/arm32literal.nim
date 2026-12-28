## T0 compiler regression client (§3.1 / docs/nimony-arm64-vdup.ru.md).
## Standalone (no Simdfony dependency): fills array[4, float32] with 3.25'f32.
## On unmodified NEXT (c50870a1) with `nimony n --cpu:arm64 -d:release`, Arkham's
## ARM64 VdupOp materializes 3.25 as binary64 and duplicates the low 32 zero bits,
## yielding four 0.0 lanes instead of 0x40500000 (3.25'f32).
import std/[syncio, assertions]

func fill(x: var array[4, float32]) {.noinline.} =
  for i in 0 ..< x.len:
    x[i] = 3.25'f32

proc main() =
  var a = default(array[4, float32])
  fill(a)
  const wantBits = 0x40500000'u32
  var mismatches = 0
  for i in 0 ..< a.len:
    let gotBits = cast[uint32](a[i])
    if gotBits != wantBits:
      echo "arm32literal mismatch lane=",
        i, " got=", a[i], " gotBits=", gotBits, " wantBits=", wantBits
      mismatches += 1
  if mismatches != 0:
    failedAssertImpl("T0 arm32literal: wrong float32 lanes on array[4, float32]")
  echo "arm32literal ok"

main()
