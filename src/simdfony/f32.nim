## Float32 slice kernels: `axpy`, `tryAxpy`, `tryAxpyWithin`,
## `dotFast`, `dotOrdered`, and `dotWide` (§4.3, §5.1, §5.3).
import simdfony/execution
import simdfony/private/[validation, float_impl]

func axpyWith*(
    exec: Execution, y: var openArray[float32], x: openArray[float32], a: float32
) =
  ## Computes `y[i] = y[i] + a * x[i]` with an explicit execution policy.
  ## Permits disjoint or identical spans; rejects unequal lengths (`length-mismatch`)
  ## and partial overlap (`span-overlap`) before any CPU probe or write.
  requireSameLen(system.len(y), system.len(x))
  requireNoPartialOverlap(y, x)
  axpyImpl(exec, y, x, a)

func axpy*(y: var openArray[float32], x: openArray[float32], a: float32) =
  ## Computes `y[i] = y[i] + a * x[i]` with automatic execution selection.
  ## Permits disjoint or identical spans; rejects unequal lengths (`length-mismatch`)
  ## and partial overlap (`span-overlap`) before any CPU probe or write.
  axpyWith(autoSelect, y, x, a)

func tryAxpy*(y: var openArray[float32], x: openArray[float32], a: float32): bool =
  ## Non-panicking `axpy`. Returns `false` with zero writes on unequal lengths or
  ## partial overlap; permits disjoint or identical spans.
  if not isOk(checkDisjointOrIdentical(y, x)):
    return false
  axpyImpl(autoSelect, y, x, a)
  true

func tryAxpyWithin*(buf: var openArray[float32], dst, src, n: int, a: float32): bool =
  ## Non-panicking `axpy` on subranges `[dst, dst+n)` and `[src, src+n)` of `buf`.
  ## Permits `n == 0` with `0 <= dst <= buf.len` and `0 <= src <= buf.len`, exact
  ## aliasing (`dst == src`), and disjoint ranges; rejects invalid ranges and
  ## partial overlap with zero writes.
  if not isOk(checkWithinRanges(system.len(buf), dst, src, n)):
    return false
  if system.`==`(n, 0):
    return true
  axpyImpl(
    autoSelect, buf.toOpenArray(dst, dst + n - 1), buf.toOpenArray(src, src + n - 1), a
  )
  true

func dotFastWith*(exec: Execution, x, y: openArray[float32]): float32 =
  ## Fast dot product allowing FMA and reassociation, with an explicit execution policy.
  ## Arbitrary span overlap is allowed; unequal lengths fail with `length-mismatch`.
  ## Empty slices return `+0.0'f32` without probing the CPU.
  requireSameLen(system.len(x), system.len(y))
  dotFastImpl(exec, x, y)

func dotFast*(x, y: openArray[float32]): float32 =
  ## Fast dot product allowing FMA and reassociation, with automatic execution selection.
  ## Empty slices return `+0.0'f32` without probing the CPU.
  dotFastWith(autoSelect, x, y)

func dotOrdered*(x, y: openArray[float32]): float32 =
  ## Strictly left-to-right binary32 dot product from `+0.0'f32` with separate
  ## binary32 rounding after each multiply and each add (no FMA, no reassociation).
  requireSameLen(system.len(x), system.len(y))
  dotOrderedImpl(x, y)

func dotWide*(x, y: openArray[float32]): float64 =
  ## Dot product widening both operands to `float64` before multiplying and
  ## accumulating in `float64`. Empty slices return `+0.0'f64`.
  requireSameLen(system.len(x), system.len(y))
  dotWideImpl(x, y)
