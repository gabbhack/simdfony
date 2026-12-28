## T0 compiler regression client (§3.1 / docs/nimony-arm64-vdup.ru.md).
## Standalone (no Simdfony dependency): fills var openArray[float32] of length 9
## with float32 literals and fused expression.
## On both PIN (e5cbbd77) and unmodified NEXT (c50870a1) with
## `nimony n --cpu:arm64 -d:release`, vector lanes get the low 32 bits of binary64
## while the scalar remainder lane gets the right binary32 value.
import std/[syncio, assertions]

func fill325(x: var openArray[float32]) {.noinline.} =
  for i in 0 ..< x.len:
    x[i] = 3.25'f32

func fill01(x: var openArray[float32]) {.noinline.} =
  for i in 0 ..< x.len:
    x[i] = 0.10000000149011612'f32

func mulAdd325(x: var openArray[float32]) {.noinline.} =
  for i in 0 ..< x.len:
    x[i] = x[i] * 2'f32 + 3.25'f32

func fillParam(x: var openArray[float32], v: float32) {.noinline.} =
  for i in 0 ..< x.len:
    x[i] = v

func fill64(x: var openArray[float64]) {.noinline.} =
  for i in 0 ..< x.len:
    x[i] = 3.25'f64

proc check32(label: string, xs: openArray[float32], wantBits: uint32): int =
  result = 0
  for i in 0 ..< xs.len:
    let gotBits = cast[uint32](xs[i])
    if gotBits != wantBits:
      if result == 0:
        echo "arm32openarray mismatch case=",
          label,
          " lane=",
          i,
          " got=",
          xs[i],
          " gotBits=",
          gotBits,
          " wantBits=",
          wantBits
      result += 1

proc main() =
  var mismatches = 0

  var a = default(array[9, float32])
  fill325(a)
  mismatches += check32("fill325", a, 0x40500000'u32)

  var b = default(array[9, float32])
  fill01(b)
  mismatches += check32("fill01", b, 0x3dcccccd'u32)

  var c = default(array[9, float32])
  for i in 0 ..< c.len:
    c[i] = 2'f32
  mulAdd325(c)
  mismatches += check32("mulAdd325", c, 0x40e80000'u32)

  var p = default(array[9, float32])
  fillParam(p, 2'f32)
  mismatches += check32("fillParam", p, 0x40000000'u32)

  var d = default(array[9, float64])
  fill64(d)
  for i in 0 ..< d.len:
    let gotBits = cast[uint64](d[i])
    if gotBits != 0x400a000000000000'u64:
      echo "arm32openarray mismatch case=fill64 lane=", i, " gotBits=", gotBits
      mismatches += 1

  if mismatches != 0:
    echo "arm32openarray total mismatches=", mismatches
    failedAssertImpl("T0 arm32openarray: wrong lanes on openArray[float32]")
  echo "arm32openarray ok"

main()
