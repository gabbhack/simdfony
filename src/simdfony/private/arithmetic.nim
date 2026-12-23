func reduceAddOrdered*[N: static[int]; T: Lane](x: Pack[N, T]): T {.inline, untyped.} =
  result = x.data[0]
  for i in 1 ..< N:
    when T is SomeSignedInt: result = result +% x.data[i]
    else: result = result + x.data[i]

func reduceAdd*[N: static[int]; T: Lane](x: Pack[N, T]): T {.inline.} = reduceAddOrdered(x)
func reduceMin*[N: static[int]; T: Lane](x: Pack[N, T]): T {.inline, untyped.} =
  result = x.data[0]
  for i in 1 ..< N:
    if x.data[i] < result: result = x.data[i]
func reduceMax*[N: static[int]; T: Lane](x: Pack[N, T]): T {.inline, untyped.} =
  result = x.data[0]
  for i in 1 ..< N:
    if result < x.data[i]: result = x.data[i]
func mulAdd*[N: static[int]; T: Lane](a, b, c: Pack[N, T]): Pack[N, T] {.inline.} = a * b + c

# Keep the intermediate in an out-of-line scalar function. No fast-math;
# mulAddSeparate is deliberately two roundings, not an emulation of FMA.
func roundedProduct(x, y: float32): float32 {.noinline.} = x * y
func roundedProduct(x, y: float64): float64 {.noinline.} = x * y
func mulAddSeparate*[N: static[int]; T: SomeFloat](a, b, c: Pack[N, T]): Pack[N, T] {.inline, untyped.} =
  result = default(Pack[N, T])
  for i in 0 ..< N: result.data[i] = roundedProduct(a.data[i], b.data[i]) + c.data[i]

func min*[N: static[int]; T: Lane](a, b: Pack[N, T]): Pack[N, T] {.inline.} = select(lt(b, a), b, a)
func max*[N: static[int]; T: Lane](a, b: Pack[N, T]): Pack[N, T] {.inline.} = select(gt(b, a), b, a)
func clamp*[N: static[int]; T: Lane](x, lo, hi: Pack[N, T]): Pack[N, T] {.inline.} = min(max(x, lo), hi)

func satAdd*[N: static[int]; T: SomeInteger](a, b: Pack[N, T]): Pack[N, T] {.inline, untyped.} =
  result = a + b
  for i in 0 ..< N:
    when T is SomeSignedInt:
      if b.data[i] < 0 and result.data[i] > a.data[i]: result.data[i] = low(T)
      elif b.data[i] > 0 and result.data[i] < a.data[i]: result.data[i] = high(T)
    else:
      if result.data[i] < a.data[i]: result.data[i] = high(T)

func satSub*[N: static[int]; T: SomeInteger](a, b: Pack[N, T]): Pack[N, T] {.inline, untyped.} =
  result = a - b
  for i in 0 ..< N:
    when T is SomeSignedInt:
      if b.data[i] > 0 and result.data[i] > a.data[i]: result.data[i] = low(T)
      elif b.data[i] < 0 and result.data[i] < a.data[i]: result.data[i] = high(T)
    else:
      if result.data[i] > a.data[i]: result.data[i] = T(0)

func `shl`*[N: static[int]; T: SomeInteger](a: Pack[N, T]; n: int): Pack[N, T] {.inline, untyped.} =
  let shift = n and (8 * sizeof(T) - 1)
  result = default(Pack[N, T])
  for i in 0 ..< N: result.data[i] = cast[T](cast[uint64](a.data[i]) shl shift)

func `shr`*[N: static[int]; T: SomeInteger](a: Pack[N, T]; n: int): Pack[N, T] {.inline, untyped.} =
  let shift = n and (8 * sizeof(T) - 1)
  result = default(Pack[N, T])
  for i in 0 ..< N: result.data[i] = a.data[i] shr shift

func rotateLeft*[N: static[int]; T: SomeUnsignedInt](a: Pack[N, T]; n: int): Pack[N, T] {.inline.} =
  let shift = n and (8 * sizeof(T) - 1)
  (a shl shift) or (a shr (8 * sizeof(T) - shift))

func rotateRight*[N: static[int]; T: SomeUnsignedInt](a: Pack[N, T]; n: int): Pack[N, T] {.inline.} =
  rotateLeft(a, 8 * sizeof(T) - (n and (8 * sizeof(T) - 1)))

func convert*[N: static[int]; T, U: Lane](_: typedesc[Pack[N, U]]; x: Pack[N, T]): Pack[N, U] {.inline, untyped.} =
  ## Like U(x) on each lane. Inputs must be representable by U.
  result = default(Pack[N, U])
  for i in 0 ..< N:
    when defined(nimNativeBackend) and defined(amd64) and T is SomeFloat and U is uint64:
      # Arkham uses a signed conversion. Above 2^63, subtract that exact
      # power of two in floating point before restoring the high bit.
      let split = T(9223372036854775808.0)
      let value = x.data[i]
      if value >= split:
        result.data[i] = uint64(value - split) or (1'u64 shl 63)
      else:
        result.data[i] = uint64(value)
    else:
      result.data[i] = U(x.data[i])

func widen*[N: static[int]; T, U: Lane](t: typedesc[Pack[N, U]]; x: Pack[N, T]): Pack[N, U] {.inline, untyped.} =
  when sizeof(U) <= sizeof(T): {.error: "widen requires larger destination lanes".}
  convert(t, x)

func narrow*[N: static[int]; T, U: Lane](t: typedesc[Pack[N, U]]; x: Pack[N, T]): Pack[N, U] {.inline, untyped.} =
  when sizeof(U) >= sizeof(T): {.error: "narrow requires smaller destination lanes".}
  convert(t, x)

func reinterpret*[N, M: static[int]; T, U: Lane](_: typedesc[Pack[M, U]]; x: Pack[N, T]): Pack[M, U] {.inline, untyped.} =
  when N * sizeof(T) != M * sizeof(U): {.error: "reinterpret requires equal byte sizes".}
  result = default(Pack[M, U])
  copyMem(cast[pointer](addr result.data[0]), cast[pointer](addr x.data[0]), N * sizeof(T))
