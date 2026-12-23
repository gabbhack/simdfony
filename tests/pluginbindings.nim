# Deliberately shadow built-ins in the caller's module. Use independent
# integer oracles so a broken binding cannot also alter the expected result.
import simdfony/multiversion, std/[assertions, syncio]

type byte = uint32
func width*(): int {.simdKernel(byte, V).} = sizeof(V)
func named(byte: int): int {.simdKernel(byte, V).} = lanes(V) + byte

simdKernel(int32, V):
  proc first(x: var openArray[int]): var int =
    x[0] += lanes(V)
    return x[0]

func len(x: openArray[float32]): int = 2
func `-`(x: float32): float32 = 23'f32
func `+`(x, y: float32): float32 = 23'f32
func `-`(x, y: float32): float32 = 23'f32
func `*`(x, y: float32): float32 = 23'f32
func `/`(x, y: float32): float32 = 23'f32

func short(x: var openArray[float32]; k: float32) {.simdLoop.} =
  for i in 0 ..< x.len: x[i] = -x[i] + k

# Include a literal to exercise the explicit pack path even on native.
func long(x: var openArray[float32]; k: float32) {.simdLoop.} =
  for i in 0 ..< x.len: x[i] = (x[i] * 2'f32 - k) / 2'f32

proc check(level: SimdLevel; auto: bool) =
  var x = default(array[69, float32])
  for i in 0 ..< 69: x[i] = float32(i)
  if auto:
    short(x, 100'f32)
    long(x, 10'f32)
  else:
    short(x, 100'f32, level)
    long(x, 10'f32, level)
  for i in 0 ..< 69: assert x[i] == float32(95-i)
  var a = [0, 1]
  first(a, level) = 72
  assert a[0] == 72 and a[1] == 1

assert width(scalar) == 1 and named(6, scalar) == 7
if supported(simd128) == simd128: assert width(simd128) == 16
for level in scalar .. avx512: check(level, false)
check(scalar, true)
echo "plugin bindings ok"
