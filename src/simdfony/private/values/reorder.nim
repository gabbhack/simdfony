## Invalid permutation indices yield zero. Gather/scatter instead require valid
## memory indices and validate all indices before any read or write (§5.2).
func shuffle*[N: static[int], T: Lane](
    a, b: Pack[N, T], order: array[N, int]
): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  for i in laneIndices(0, N):
    let j = order[i]
    if validIndex(j, N):
      result.data[i] = a.data[j]
    elif validSecondIndex(j, N):
      result.data[i] = b.data[j - N]

func swizzle*[N: static[int], T: Lane](
    a: Pack[N, T], order: array[N, int]
): Pack[N, T] {.inline.} =
  shuffle(a, default(Pack[N, T]), order)

func zip*[N: static[int], T: Lane](
    a, b: Pack[N, T]
): tuple[lo, hi: Pack[N, T]] {.inline.} =
  ## Split the interleaved sequence a0 b0 a1 b1 ... into two packs.
  var x = default(array[2, Pack[N, T]])
  for i in laneIndices(0, N):
    x[(2 * i) div N].data[(2 * i) mod N] = a.data[i]
    x[(2 * i + 1) div N].data[(2 * i + 1) mod N] = b.data[i]
  return (lo: x[0], hi: x[1])

func unzip*[N: static[int], T: Lane](
    lo, hi: Pack[N, T]
): tuple[a, b: Pack[N, T]] {.inline.} =
  let x = [lo, hi]
  result = (a: default(Pack[N, T]), b: default(Pack[N, T]))
  for i in laneIndices(0, N):
    result.a.data[i] = x[(2 * i) div N].data[(2 * i) mod N]
    result.b.data[i] = x[(2 * i + 1) div N].data[(2 * i + 1) mod N]

func compress*[N: static[int], T: Lane](
    a: Pack[N, T], m: Mask[N]
): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  # Static compile-time SIMD compaction only — zero runtime CPU probing.
  when compactHardware and (
    (sizeof(T) == 1 and N mod 16 == 0 and (N >= 32 or not defined(amd64))) or
    (defined(amd64) and N * sizeof(T) == 64)
  ):
    if compactArray(result.data, a.data, m.toBitMask):
      return
  var j = 0
  for i in laneIndices(0, N):
    if m[i]:
      result.data[j] = a.data[i]
      inc j

func expand*[N: static[int], T: Lane](
    a: Pack[N, T], m: Mask[N]
): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  var j = 0
  for i in laneIndices(0, N):
    if m[i]:
      result.data[i] = a.data[j]
      inc j

func gather*[N: static[int], T: Lane](
    _: typedesc[Pack[N, T]], xs: openArray[T], indices: array[N, int]
): Pack[N, T] {.inline.} =
  let spanLen = system.len(xs)
  for i in laneIndices(0, N):
    if not validIndex(indices[i], spanLen):
      failInvalidIndex()
  result = default(Pack[N, T])
  for i in laneIndices(0, N):
    result.data[i] = xs[indices[i]]

func scatter*[N: static[int], T: Lane](
    xs: var openArray[T], indices: array[N, int], a: Pack[N, T]
) {.inline.} =
  # `indices` can be a by-reference view of xs. Snapshot and validate all
  # indices BEFORE writing any lane; duplicates write in increasing order.
  let original = indices
  let spanLen = system.len(xs)
  for i in laneIndices(0, N):
    if not validIndex(original[i], spanLen):
      failInvalidIndex()
  for i in laneIndices(0, N):
    xs[original[i]] = a.data[i]

func tryScatter*[N: static[int], T: Lane](
    xs: var openArray[T], indices: array[N, int], a: Pack[N, T]
): bool =
  ## Reject any invalid index before writing. Scatter snapshots aliased indices
  ## and visits lanes in increasing order, so the last duplicate still wins.
  let original = indices
  let spanLen = system.len(xs)
  for i in laneIndices(0, N):
    if not validIndex(original[i], spanLen):
      return false
  for i in laneIndices(0, N):
    xs[original[i]] = a.data[i]
  true

func loadInterleaved*[N: static[int], T: Lane](
    t: typedesc[Pack[N, T]], xs: openArray[T], i: int
): tuple[a, b: Pack[N, T]] {.inline.} =
  if not validFullRange(i, system.len(xs), 2 * N):
    failInvalidRange()
  unzip(load(t, xs, i), load(t, xs, i + N))

func storeInterleaved*[N: static[int], T: Lane](
    xs: var openArray[T], i: int, a, b: Pack[N, T]
) {.inline.} =
  if not validFullRange(i, system.len(xs), 2 * N):
    failInvalidRange()
  let x = zip(a, b)
  store(xs, i, x.lo)
  store(xs, i + N, x.hi)

type GatherPlan*[N: static[int]] = object
  ## All-zero default is a valid plan for every nonempty span. Store the
  ## maximum, not the required length: even high(int) must not overflow.
  when checkedLanes(N) > 0:
    indices: array[N, int]
  maximum: int

func prepareGather*[N: static[int]](indices: array[N, int]): Option[GatherPlan[N]] =
  var plan = GatherPlan[N](indices: indices, maximum: 0)
  for i in laneIndices(0, N):
    let idx = plan.indices[i]
    if system.`<`(idx, 0):
      return options.none[GatherPlan[N]]()
    if system.`<`(plan.maximum, idx):
      plan.maximum = idx
  some(plan)

func gather*[N: static[int], T: Lane](
    xs: openArray[T], plan: GatherPlan[N]
): Pack[N, T] {.inline.} =
  if not validIndex(plan.maximum, system.len(xs)):
    failInvalidIndex()
  result = default(Pack[N, T])
  for i in laneIndices(0, N):
    result.data[i] = xs[plan.indices[i]]

func tryGather*[N: static[int], T: Lane](
    xs: openArray[T], plan: GatherPlan[N]
): Option[Pack[N, T]] =
  if not validIndex(plan.maximum, system.len(xs)):
    return options.none[Pack[N, T]]()
  some(xs.gather(plan))

func tryGather*[N: static[int], T: Lane](
    V: typedesc[Pack[N, T]], xs: openArray[T], indices: array[N, int]
): Option[Pack[N, T]] =
  let spanLen = system.len(xs)
  for i in laneIndices(0, N):
    if not validIndex(indices[i], spanLen):
      return options.none[Pack[N, T]]()
  some(V.gather(xs, indices))
