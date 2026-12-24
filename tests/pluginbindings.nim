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

func `==`(x, y: int32): bool = false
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
  for i in 0 .. 68: x[i] = float32(i)
  if auto:
    short(x, 100'f32)
    long(x, 10'f32)
  else:
    short(x, 100'f32, level)
    long(x, 10'f32, level)
  for i in 0 .. 68: assert x[i] == float32(system.`-`(95, i))
  var a = [0, 1]
  first(a, level) = 72
  assert a[0] == 72 and a[1] == 1

assert width(scalar) == 1 and named(6, scalar) == 7
if supported(simd128) == simd128: assert width(simd128) == 16
for level in scalar .. avx512: check(level, false)
check(scalar, true)

simdKernel(int32, V):
  func borrow(xs: openArray[int]): lent int =
    return xs[0]

func `[]`(x: array[4, float32]; i: int): float32 = 12'f32
func `[]`(x: var openArray[float32]; i: int): var float32 = system.`[]`(x, 0)
func `-`(a, b: int): int = -1
iterator `..<`(a, b: int): int = yield a

func increment(xs: var openArray[float32]; system: float32) {.simdLoop.} =
  ## Check that the parameter name and doc comments are both allowed.
  for i in 0 ..< xs.len:
    ## Also use a literal to force explicit packs even on native.
    xs[i] = (xs[i] + system) * 1'f32

proc checkIndices(auto: bool; level: SimdLevel) =
  var x = default(array[69, float32])
  for i in 0 .. 68: x[i] = float32(i)
  if auto: increment(x, 1'f32)
  else: increment(x, 1'f32, level)
  for i in 0 .. 68: assert x[i] == float32(i + 1)
  let input = [42, 43]
  assert borrow(input, level) == 42

for cap in scalar .. avx512: checkIndices(false, cap)
checkIndices(true, scalar)
echo "plugin bindings ok"
