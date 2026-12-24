## Invalid permutation indices yield zero. Gather/scatter instead require valid
## memory indices. Scatter visits lanes in increasing order (last writer wins).
func shuffle*[N: static[int]; T: Lane](a, b: Pack[N, T]; order: array[N, int]): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  for i in laneIndices(0, N):
    let j = order[i]
    if j >= 0 and j < N: result.data[i] = a.data[j]
    elif j >= N and j < 2 * N: result.data[i] = b.data[j-N]

func swizzle*[N: static[int]; T: Lane](a: Pack[N, T]; order: array[N, int]): Pack[N, T] {.inline.} =
  shuffle(a, default(Pack[N, T]), order)

func zip*[N: static[int]; T: Lane](a, b: Pack[N, T]): tuple[lo, hi: Pack[N, T]] {.inline.} =
  ## Split the interleaved sequence a0 b0 a1 b1 ... into two packs.
  var x = default(array[2, Pack[N, T]])
  for i in laneIndices(0, N):
    x[(2*i) div N].data[(2*i) mod N] = a.data[i]
    x[(2*i+1) div N].data[(2*i+1) mod N] = b.data[i]
  return (lo: x[0], hi: x[1])

func unzip*[N: static[int]; T: Lane](lo, hi: Pack[N, T]): tuple[a, b: Pack[N, T]] {.inline.} =
  let x = [lo, hi]
  result = (a: default(Pack[N, T]), b: default(Pack[N, T]))
  for i in laneIndices(0, N):
    result.a.data[i] = x[(2*i) div N].data[(2*i) mod N]
    result.b.data[i] = x[(2*i+1) div N].data[(2*i+1) mod N]

func compress*[N: static[int]; T: Lane](a: Pack[N, T]; m: Mask[N]): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  # For one 16-byte x86 pack the SSSE3 call and shuffle controls can cost
  # more than the whole portable loop. Keep it out of that instantiation.
  when compactHardware and ((sizeof(T) == 1 and N mod 16 == 0 and
      (N >= 32 or not defined(amd64))) or
      (defined(amd64) and N * sizeof(T) == 64)):
    if compactArray(result.data, a.data, m.toBitMask): return
  var j = 0
  for i in laneIndices(0, N):
    if m[i]:
      result.data[j] = a.data[i]
      inc j

func expand*[N: static[int]; T: Lane](a: Pack[N, T]; m: Mask[N]): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  var j = 0
  for i in laneIndices(0, N):
    if m[i]:
      result.data[i] = a.data[j]
      inc j

func gather*[N: static[int]; T: Lane](_: typedesc[Pack[N, T]]; xs: openArray[T]; indices: array[N, int]): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  for i in laneIndices(0, N): result.data[i] = xs[indices[i]]

func scatter*[N: static[int]; T: Lane](xs: var openArray[T]; indices: array[N, int]; a: Pack[N, T]) {.inline.} =
  # `indices` can be a by-reference view of xs. Snapshot before writing.
  let original = indices
  for i in laneIndices(0, N): xs[original[i]] = a.data[i]

func tryScatter*[N: static[int]; T: Lane](xs: var openArray[T]; indices: array[N, int]; a: Pack[N, T]): bool =
  ## Reject any invalid index before writing. Scatter snapshots aliased indices
  ## and visits lanes in increasing order, so the last duplicate still wins.
  for i in indices:
    if i < 0 or i >= xs.len: return false
  xs.scatter(indices, a)
  true

func loadInterleaved*[N: static[int]; T: Lane](t: typedesc[Pack[N, T]]; xs: openArray[T]; i: int): tuple[a, b: Pack[N, T]]
    {.inline, requires: i >= 0 and i <= xs.len - 2 * N.} =
  unzip(load(t, xs, i), load(t, xs, i+N))

func storeInterleaved*[N: static[int]; T: Lane](xs: var openArray[T]; i: int; a, b: Pack[N, T])
    {.inline, requires: i >= 0 and i <= xs.len - 2 * N.} =
  let x = zip(a, b)
  store(xs, i, x.lo)
  store(xs, i+N, x.hi)

type GatherPlan*[N: static[int]] = object
  ## All-zero default is a valid plan for every nonempty span. Store the
  ## maximum, not the required length: even high(int) must not overflow.
  when checkedLanes(N) > 0:
    indices: array[N, int]
  maximum: int

func prepareGather*[N: static[int]](indices: array[N, int]): Option[GatherPlan[N]] =
  var plan = GatherPlan[N](indices: indices, maximum: 0)
  for i in indices:
    if i < 0: return options.none[GatherPlan[N]]()
    if i > plan.maximum: plan.maximum = i
  some(plan)

func gather*[N: static[int]; T: Lane](xs: openArray[T]; plan: GatherPlan[N]): Pack[N, T]
    {.inline, requires: plan.maximum < xs.len.} =
  gather(Pack[N, T], xs, plan.indices)

func tryGather*[N: static[int]; T: Lane](xs: openArray[T]; plan: GatherPlan[N]): Option[Pack[N, T]] =
  if plan.maximum >= xs.len: return options.none[Pack[N, T]]()
  some(xs.gather(plan))

func tryGather*[N: static[int]; T: Lane](V: typedesc[Pack[N, T]]; xs: openArray[T];
    indices: array[N, int]): Option[Pack[N, T]] =
  for i in indices:
    if i < 0 or i >= xs.len: return options.none[Pack[N, T]]()
  some(V.gather(xs, indices))
