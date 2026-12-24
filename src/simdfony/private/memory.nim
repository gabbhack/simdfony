func `[]`*[N: static[int]; T: Lane](x: Pack[N, T]; i: int): T {.inline, requires: i >= 0 and i < N.} =
  x.data[i]

func zero*[N: static[int]; T: Lane](_: typedesc[Pack[N, T]]): Pack[N, T] {.inline.} =
  default(Pack[N, T])

func splat*[N: static[int]; T: Lane](_: typedesc[Pack[N, T]]; k: T): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  for i in laneIndices(0, N): result.data[i] = k

func iota*[N: static[int]; T: Lane](_: typedesc[Pack[N, T]]): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  for i in laneIndices(0, N): result.data[i] = T(i)

func load*[N: static[int]; T: Lane](_: typedesc[Pack[N, T]]; xs: openArray[T]; i: int): Pack[N, T]
    {.inline, requires: i >= 0 and i <= xs.len - N.} =
  result = default(Pack[N, T])
  when accelerateBytes:
    # One checked span, not one bounds check per lane. The contract is also
    # enforced here for clients that do not use static contract checking.
    if i < 0 or i > xs.len - N: failedAssertImpl("Simdfony: short span")
    copyMem(cast[pointer](addr result.data[0]), cast[pointer](addr xs[i]), sizeof(T) * N)
  else:
    for j in laneIndices(0, N): result.data[j] = xs[i+j]

func store*[N: static[int]; T: Lane](xs: var openArray[T]; i: int; x: Pack[N, T])
    {.inline, requires: i >= 0 and i <= xs.len - N.} =
  when accelerateBytes:
    if i < 0 or i > xs.len - N: failedAssertImpl("Simdfony: short span")
    copyMem(cast[pointer](addr xs[i]), cast[pointer](addr x.data[0]), sizeof(T) * N)
  else:
    for j in laneIndices(0, N): xs[i+j] = x.data[j]

func loadPart*[N: static[int]; T: Lane](_: typedesc[Pack[N, T]]; xs: openArray[T]; i: int): tuple[value: Pack[N, T], count: int]
    {.inline, requires: i >= 0 and i <= xs.len.} =
  ## Zero-fill inactive lanes. Never read or take the address of an inactive lane.
  var x = default(Pack[N, T])
  let n = min(N, xs.len - i)
  for j in laneIndices(0, n): x.data[j] = xs[i+j]
  return (value: x, count: n)

func storePart*[N: static[int]; T: Lane](xs: var openArray[T]; i: int; x: Pack[N, T]; n: int)
    {.inline, requires: i >= 0 and n >= 0 and n <= N and i <= xs.len - n.} =
  for j in laneIndices(0, n): xs[i+j] = x.data[j]

func select*[N: static[int]; T: Lane](m: Mask[N]; a, b: Pack[N, T]): Pack[N, T] {.inline.} =
  result = b
  for i in laneIndices(0, N):
    if m[i]: result.data[i] = a.data[i]

func masked*[N: static[int]; T: Lane](m: Mask[N]; a: Pack[N, T]): Pack[N, T] {.inline.} =
  select(m, a, default(Pack[N, T]))

func len*[N: static[int]; T: Lane](v: Pack[N, T]): int {.inline.} =
  ## Number of lanes in a value. Use `V.lanes` for a pack type.
  N

iterator items*[N: static[int]; T: Lane](v: Pack[N, T]): T =
  ## Read lanes in increasing index order, by value.
  for i in laneIndices(0, N): yield v.data[i]

iterator pairs*[N: static[int]; T: Lane](v: Pack[N, T]): tuple[key: int, val: T] =
  for i in laneIndices(0, N): yield (i, v.data[i])
