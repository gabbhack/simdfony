# Exactly one variable-width specialization. tools/scalable.sh observes its
# entry address under QEMU without adding test hooks to the dispatcher.
import simdfony/multiversion, std/assertions

# std/cmdline depends on the Linux POSIX ABI, missing for RV64 on this pin.
proc getenv(name: cstring): cstring {.importc, header: "<stdlib.h>".}

# A client overload must not change the result of the HWCAP check.
func `==`(a, b: cint): bool = false

proc transform(x: var openArray[float32]; a, b: float32) {.simdLoop.} =
  for i in 0 ..< x.len:
    x[i] = -(x[i] * x[i] - a) / (b + 1'f32)

proc check(auto: bool; level: SimdLevel) =
  var x = default(array[133, float32])
  for i in 0 ..< x.len: x[i] = float32(i)
  if auto: transform(x, 2'f32, 3'f32)
  else: transform(x, 2'f32, 3'f32, level)
  for i in 0 ..< x.len: assert x[i] == float32(2-i*i)/4'f32

if getenv("SIMDFONY_CAPPED") == nil:
  check(true, scalar)
else:
  # A single run covers every explicit ceiling, including avx512.
  for level in scalar .. avx512: check(false, level)
