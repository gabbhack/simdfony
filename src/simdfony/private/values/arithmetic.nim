func reduceAddOrdered*[N: static[int], T: Lane](x: Pack[N, T]): T {.inline.} =
  result = x.data[0]
  for i in laneIndices(1, N):
    result = laneAdd(result, x.data[i])

func reduceAdd*[N: static[int], T: Lane](x: Pack[N, T]): T {.inline.} =
  reduceAddOrdered(x)

func reduceMin*[N: static[int], T: Lane](x: Pack[N, T]): T {.inline.} =
  result = x.data[0]
  for i in laneIndices(1, N):
    if laneLt(x.data[i], result):
      result = x.data[i]

func reduceMax*[N: static[int], T: Lane](x: Pack[N, T]): T {.inline.} =
  result = x.data[0]
  for i in laneIndices(1, N):
    if laneLt(result, x.data[i]):
      result = x.data[i]

func mulAdd*[N: static[int], T: Lane](a, b, c: Pack[N, T]): Pack[N, T] {.inline.} =
  a * b + c

# Keep the intermediate in an out-of-line scalar function. No fast-math;
# mulAddSeparate is deliberately two roundings, not an emulation of FMA.
func roundedProduct[T: SomeFloat](x, y: T): T {.noinline.} =
  laneMul(x, y)

func mulAddSeparate*[N: static[int], T: SomeFloat](
    a, b, c: Pack[N, T]
): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  for i in laneIndices(0, N):
    result.data[i] = laneAdd(roundedProduct(a.data[i], b.data[i]), c.data[i])

func min*[N: static[int], T: Lane](a, b: Pack[N, T]): Pack[N, T] {.inline.} =
  select(lt(b, a), b, a)
func max*[N: static[int], T: Lane](a, b: Pack[N, T]): Pack[N, T] {.inline.} =
  select(gt(b, a), b, a)
func clamp*[N: static[int], T: Lane](x, lo, hi: Pack[N, T]): Pack[N, T] {.inline.} =
  min(max(x, lo), hi)

func satAdd*[N: static[int], T: SomeInteger](a, b: Pack[N, T]): Pack[N, T] {.inline.} =
  result = a + b
  for i in laneIndices(0, N):
    when T is SomeSignedInt:
      if laneLt(b.data[i], T(0)) and laneLt(a.data[i], result.data[i]):
        result.data[i] = low(T)
      elif laneLt(T(0), b.data[i]) and laneLt(result.data[i], a.data[i]):
        result.data[i] = high(T)
    else:
      if laneLt(result.data[i], a.data[i]):
        result.data[i] = high(T)

func satSub*[N: static[int], T: SomeInteger](a, b: Pack[N, T]): Pack[N, T] {.inline.} =
  result = a - b
  for i in laneIndices(0, N):
    when T is SomeSignedInt:
      if laneLt(T(0), b.data[i]) and laneLt(a.data[i], result.data[i]):
        result.data[i] = low(T)
      elif laneLt(b.data[i], T(0)) and laneLt(result.data[i], a.data[i]):
        result.data[i] = high(T)
    else:
      if laneLt(a.data[i], result.data[i]):
        result.data[i] = T(0)

func `shl`*[N: static[int], T: SomeInteger](
    a: Pack[N, T], n: int
): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  for i in laneIndices(0, N):
    result.data[i] = shiftLeftBits(a.data[i], n)

func laneShr[T: SomeInteger](x: T, n: int): T {.inline, untyped.} =
  system.`shr`(x, n)

func `shr`*[N: static[int], T: SomeInteger](
    a: Pack[N, T], n: int
): Pack[N, T] {.inline.} =
  let shift = n and (8 * sizeof(T) - 1)
  result = default(Pack[N, T])
  for i in laneIndices(0, N):
    result.data[i] = laneShr(a.data[i], shift)

func rotateLeft*[N: static[int], T: SomeUnsignedInt](
    a: Pack[N, T], n: int
): Pack[N, T] {.inline.} =
  let shift = n and (8 * sizeof(T) - 1)
  (a shl shift) or (a shr (8 * sizeof(T) - shift))

func rotateRight*[N: static[int], T: SomeUnsignedInt](
    a: Pack[N, T], n: int
): Pack[N, T] {.inline.} =
  rotateLeft(a, 8 * sizeof(T) - (n and (8 * sizeof(T) - 1)))

func convert*[N: static[int], T, U: Lane](
    _: typedesc[Pack[N, U]], x: Pack[N, T]
): Pack[N, U] {.inline.} =
  ## Like U(x) on each lane. Inputs must be representable by U.
  result = default(Pack[N, U])
  for i in laneIndices(0, N):
    when defined(nimNativeBackend) and defined(amd64) and T is SomeFloat and U is uint64:
      # Arkham uses a signed conversion. Above 2^63, subtract that exact
      # power of two in floating point before restoring the high bit.
      let split = T(9223372036854775808.0)
      let value = x.data[i]
      if laneLe(split, value):
        result.data[i] = U(uint64(laneSub(value, split)) or (1'u64 shl 63))
      else:
        result.data[i] = U(uint64(value))
    else:
      result.data[i] = U(x.data[i])

func widen*[N: static[int], T, U: Lane](
    t: typedesc[Pack[N, U]], x: Pack[N, T]
): Pack[N, U] {.inline.} =
  when sizeof(U) <= sizeof(T):
    {.error: "widen requires larger destination lanes".}
  convert(t, x)

func narrow*[N: static[int], T, U: Lane](
    t: typedesc[Pack[N, U]], x: Pack[N, T]
): Pack[N, U] {.inline.} =
  when sizeof(U) >= sizeof(T):
    {.error: "narrow requires smaller destination lanes".}
  convert(t, x)

func reinterpret*[N, M: static[int], T, U: Lane](
    _: typedesc[Pack[M, U]], x: Pack[N, T]
): Pack[M, U] {.inline.} =
  result = default(Pack[M, U])
  bitCopy(result.data, x.data)

# One wider standard integer width adds at least eight bits. Even going
# unsigned -> signed leaves seven, enough for at most 64 lanes.
func reduceAddAs*[N: static[int], T, U: SomeInteger](
    _: typedesc[U], v: Pack[N, T]
): U {.inline.} =
  when T is SomeSignedInt and U is SomeUnsignedInt:
    {.error: "signed lanes require a signed accumulator".}
  when sizeof(U) < sizeof(T) or (
    sizeof(U) == sizeof(T) and (N > 1 or (T is SomeUnsignedInt and U is SomeSignedInt))
  ):
    {.error: "accumulator cannot hold the full pack sum".}
  result = U(v.data[0])
  for i in laneIndices(1, N):
    result = laneAdd(result, U(v.data[i]))

func narrowSat*[N: static[int], T, U: SomeInteger](
    _: typedesc[Pack[N, U]], v: Pack[N, T]
): Pack[N, U] {.inline.} =
  when sizeof(U) >= sizeof(T):
    {.error: "narrowSat requires smaller destination lanes".}
  result = default(Pack[N, U])
  for i in laneIndices(0, N):
    let x = v.data[i]
    # Compare in the source type; do not convert an out-of-range lane.
    when T is SomeSignedInt:
      if laneLt(x, T(low(U))):
        result.data[i] = low(U)
        continue
    if laneLt(T(high(U)), x):
      result.data[i] = high(U)
    else:
      result.data[i] = U(x)
