## Compilation must fail if internal operations resolve in this client instead.
import simdfony/multiversion, std/[assertions, syncio]

func `<`(a, b: int): bool = false
func len(xs: openArray[float32]): int {.error.}
func `+`(a, b: float32): float32 {.error.}
func `*`(a, b: float32): float32 {.error.}
func supported(request: SimdLevel): SimdLevel {.error.}

func affine(x: var openArray[float32]; gain, bias: float32) {.simdLoop.} =
  for i in 0 ..< x.len:
    x[i] = x[i] * gain + bias

func twice(x: var openArray[float32]) {.simdKernel(float32, V).} =
  simdMap(V, x, v): v + v

var values = [1'f32, 2'f32, 3'f32, 4'f32, 5'f32]
affine(values, 2'f32, 1'f32)
twice(values, scalar)
simdMap(F32x4, values, v): v * F32x4.splat(2'f32)
assert values[0] == 12'f32 and values[4] == 44'f32
when defined(simdfonyTestBinding):
  # This control deliberately bypasses the plugin.
  echo len(values.toOpenArray(0, 4))
echo "forbidden bindings ok"
