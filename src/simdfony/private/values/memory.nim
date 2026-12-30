func `[]`*[N: static[int], T: Lane](x: Pack[N, T], i: int): T {.inline.} =
  if not validIndex(i, N):
    failInvalidIndex()
  x.data[i]

func zero*[N: static[int], T: Lane](_: typedesc[Pack[N, T]]): Pack[N, T] {.inline.} =
  default(Pack[N, T])

func splat*[N: static[int], T: Lane](
    _: typedesc[Pack[N, T]], k: T
): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  for i in laneIndices(0, N):
    result.data[i] = k

func iota*[N: static[int], T: Lane](_: typedesc[Pack[N, T]]): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  for i in laneIndices(0, N):
    result.data[i] = T(i)

func load*[N: static[int], T: Lane](
    _: typedesc[Pack[N, T]], xs: openArray[T], i: int
): Pack[N, T] {.inline.} =
  if not validFullRange(i, system.len(xs), N):
    failInvalidRange()
  result = default(Pack[N, T])
  when accelerateBytes:
    readArray(result.data, xs, i)
  else:
    for j in laneIndices(0, N):
      result.data[j] = checkedLane(xs, i + j)

func store*[N: static[int], T: Lane](
    xs: var openArray[T], i: int, x: Pack[N, T]
) {.inline.} =
  if not validFullRange(i, system.len(xs), N):
    failInvalidRange()
  when accelerateBytes:
    writeArray(xs, i, x.data)
  else:
    for j in laneIndices(0, N):
      xs[i + j] = x.data[j]

# A partial load at the end of the span must return zero, not one full pack.
func activeCount(
    left, width: int
): int {.
    inline,
    requires: left >= 0 and width > 0,
    ensures:
      result >= 0 and result <= left and result <= width and
      (result >= left or result >= width)
.} =
  if left < width:
    return left
  return width

func loadPart*[N: static[int], T: Lane](
    _: typedesc[Pack[N, T]], xs: openArray[T], i: int
): tuple[value: Pack[N, T], count: int] {.inline.} =
  ## Zero-fill inactive lanes. Never read or take the address of an inactive lane.
  let spanLen = system.len(xs)
  if not validPartLoad(i, spanLen):
    failInvalidRange()
  var x = default(Pack[N, T])
  let n = activeCount(spanLen - i, N)
  for j in laneIndices(0, n):
    x.data[j] = xs[i + j]
  return (value: x, count: n)

func storePart*[N: static[int], T: Lane](
    xs: var openArray[T], i: int, x: Pack[N, T], n: int
) {.inline.} =
  if not validPartStore(i, system.len(xs), n, N):
    failInvalidRange()
  for j in laneIndices(0, n):
    xs[i + j] = x.data[j]

func select*[N: static[int], T: Lane](
    m: Mask[N], a, b: Pack[N, T]
): Pack[N, T] {.inline.} =
  result = b
  for i in laneIndices(0, N):
    if m[i]:
      result.data[i] = a.data[i]

func masked*[N: static[int], T: Lane](
    m: Mask[N], a: Pack[N, T]
): Pack[N, T] {.inline.} =
  select(m, a, default(Pack[N, T]))

func len*[N: static[int], T: Lane](v: Pack[N, T]): int {.inline.} =
  ## Number of lanes in a value. Use `V.lanes` for a pack type.
  N

iterator items*[N: static[int], T: Lane](v: Pack[N, T]): T =
  ## Read lanes in increasing index order, by value.
  let snapshot = v
  for i in laneIndices(0, N):
    yield snapshot.data[i]

iterator pairs*[N: static[int], T: Lane](v: Pack[N, T]): tuple[key: int, val: T] =
  let snapshot = v
  for i in laneIndices(0, N):
    yield (i, snapshot.data[i])

func tryLoad*[N: static[int], T: Lane](
    V: typedesc[Pack[N, T]], xs: openArray[T], i: int
): Option[Pack[N, T]] =
  ## Require the entire pack, without adding N to an unchecked offset.
  if not validFullRange(i, system.len(xs), N):
    return options.none[Pack[N, T]]()
  some(V.load(xs, i))

func tryStore*[N: static[int], T: Lane](
    xs: var openArray[T], i: int, v: Pack[N, T]
): bool =
  if not validFullRange(i, system.len(xs), N):
    return false
  xs.store(i, v)
  true
