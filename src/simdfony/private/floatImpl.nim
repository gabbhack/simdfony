## Float32 slice implementations and whole-pass dispatch (§5.3, §6.1–6.3).
## Callers (`simdfony/f32`) validate lengths and span relations before entering here.
import simdfony/execution
from simdfony/private/lanes import laneIndices
import simdfony/private/[facts, plan]
import simdfony/private/trusted/[probe, f32ops]

# Keep the binary32 multiplication separate from addition so neither FMA nor
# reassociation can change rounding in `dotOrdered` (§5.3).
func roundedProduct(a, b: float32): float32 {.noinline.} =
  a * b

func dotOrderedImpl*(x, y: openArray[float32]): float32 =
  ## Left fold from `+0.0'f32` with separate binary32 rounding after each multiply and add.
  result = 0.0'f32
  for i in laneIndices(0, system.len(x)):
    result = result + roundedProduct(x[i], y[i])

func dotWideImpl*(x, y: openArray[float32]): float64 =
  ## Widen both operands to `float64` BEFORE multiplying; accumulate in `float64`.
  result = 0.0'f64
  for i in laneIndices(0, system.len(x)):
    result = result + float64(x[i]) * float64(y[i])

func axpyPlain*(y: var openArray[float32]; x: openArray[float32]; a: float32) =
  for i in laneIndices(0, system.len(x)):
    let xi = x[i]
    let yi = y[i]
    y[i] = yi + a * xi

func dotPlain*(x, y: openArray[float32]): float32 =
  result = 0.0'f32
  for i in laneIndices(0, system.len(x)):
    result = result + x[i] * y[i]

func axpyImpl*(exec: Execution; y: var openArray[float32]; x: openArray[float32]; a: float32) =
  let n = system.len(x)
  if system.`==`(n, 0):
    return
  let cpu =
    if needsF32Probe(currentBuild, exec, n, f32OpAxpy): probeCpu()
    else: cpuNone
  case chooseF32(currentBuild, cpu, exec, n, f32OpAxpy)
  of f32Plain:
    axpyPlain(y, x, a)
  of f32Block4:
    when hasMultiX86:
      axpySse2(y, x, a)
    elif hasCNeon:
      axpyNeon(y, x, a)
    elif flagNativeBackend and not flagScalar and currentArch == archAmd64:
      axpyNative4(y, x, a)
    else:
      axpyPlain(y, x, a)
  of f32Block8:
    when hasMultiX86:
      if featFma in cpu:
        axpyAvx2Fma(y, x, a)
      else:
        axpyAvx2(y, x, a)
    else:
      axpyPlain(y, x, a)
  of f32Block16:
    when hasMultiX86:
      axpyAvx512(y, x, a)
    else:
      axpyPlain(y, x, a)
  of f32Sve:
    when hasCSve:
      axpySve(y, x, a)
    else:
      axpyPlain(y, x, a)
  of f32Rvv:
    when hasCRvv:
      axpyRvv(y, x, a)
    else:
      axpyPlain(y, x, a)

func dotFastImpl*(exec: Execution; x, y: openArray[float32]): float32 =
  let n = system.len(x)
  if system.`==`(n, 0):
    return 0.0'f32
  let cpu =
    if needsF32Probe(currentBuild, exec, n, f32OpDotFast): probeCpu()
    else: cpuNone
  case chooseF32(currentBuild, cpu, exec, n, f32OpDotFast)
  of f32Plain:
    dotPlain(x, y)
  of f32Block4:
    when hasMultiX86:
      dotSse2(x, y)
    elif hasCNeon:
      dotNeon(x, y)
    elif flagNativeBackend and not flagScalar and currentArch == archAmd64:
      dotNative4(x, y)
    else:
      dotPlain(x, y)
  of f32Block8:
    when hasMultiX86:
      if featFma in cpu:
        dotAvx2Fma(x, y)
      else:
        dotAvx2(x, y)
    else:
      dotPlain(x, y)
  of f32Block16:
    when hasMultiX86:
      dotAvx512(x, y)
    else:
      dotPlain(x, y)
  of f32Sve:
    when hasCSve:
      dotSve(x, y)
    else:
      dotPlain(x, y)
  of f32Rvv:
    when hasCRvv:
      dotRvv(x, y)
    else:
      dotPlain(x, y)
