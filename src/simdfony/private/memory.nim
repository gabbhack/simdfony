func `[]`*[N: static[int]; T: Lane](x: Pack[N, T]; i: int): T {.inline, requires: i >= 0 and i < N.} =
  x.data[i]

func zero*[N: static[int]; T: Lane](_: typedesc[Pack[N, T]]): Pack[N, T] {.inline.} =
  default(Pack[N, T])

func splat*[N: static[int]; T: Lane](_: typedesc[Pack[N, T]]; k: T): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  for i in 0 ..< N: result.data[i] = k

func iota*[N: static[int]; T: Lane](_: typedesc[Pack[N, T]]): Pack[N, T] {.inline, untyped.} =
  result = default(Pack[N, T])
  for i in 0 ..< N: result.data[i] = T(i)

func load*[N: static[int]; T: Lane](_: typedesc[Pack[N, T]]; xs: openArray[T]; i: int): Pack[N, T]
    {.inline, requires: i >= 0 and i <= xs.len - N.} =
  result = default(Pack[N, T])
  for j in 0 ..< N: result.data[j] = xs[i+j]

func store*[N: static[int]; T: Lane](xs: var openArray[T]; i: int; x: Pack[N, T])
    {.inline, requires: i >= 0 and i <= xs.len - N.} =
  for j in 0 ..< N: xs[i+j] = x.data[j]

func loadPart*[N: static[int]; T: Lane](_: typedesc[Pack[N, T]]; xs: openArray[T]; i: int): tuple[value: Pack[N, T], count: int]
    {.inline, requires: i >= 0 and i <= xs.len.} =
  ## Zero-fill inactive lanes. Never read or take the address of an inactive lane.
  var x = default(Pack[N, T])
  let n = min(N, xs.len - i)
  for j in 0 ..< n: x.data[j] = xs[i+j]
  return (value: x, count: n)

func storePart*[N: static[int]; T: Lane](xs: var openArray[T]; i: int; x: Pack[N, T]; n: int)
    {.inline, requires: i >= 0 and n >= 0 and n <= N and i <= xs.len - n.} =
  for j in 0 ..< n: xs[i+j] = x.data[j]

func select*[N: static[int]; T: Lane](m: Mask[N]; a, b: Pack[N, T]): Pack[N, T] {.inline.} =
  result = b
  for i in 0 ..< N:
    if m[i]: result.data[i] = a.data[i]

func masked*[N: static[int]; T: Lane](m: Mask[N]; a: Pack[N, T]): Pack[N, T] {.inline.} =
  select(m, a, default(Pack[N, T]))
