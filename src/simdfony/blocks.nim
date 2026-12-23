## Read-only block iterators and in-place lane-local transforms.
import simdfony/vectors

# Separate yields let the compiler specialize the full-block body. No division,
# tail masking or per-pack length test is needed in the main loop.
iterator chunks[N: static[int]; T: Lane](
    xs: openArray[T]; V: typedesc[Pack[N, T]]; withTail: static[bool]):
    tuple[offset: int, value: Pack[N, T], count: int] =
  var i = 0
  while i <= xs.len - N:
    yield (i, V.load(xs, i), N)
    inc i, N
  if withTail and i < xs.len:
    let (v, n) = V.loadPart(xs, i)
    yield (i, v, n)

iterator fullPacks*[N: static[int]; T: Lane](xs: openArray[T]; V: typedesc[Pack[N, T]]):
    tuple[offset: int, value: Pack[N, T]] =
  ## Consecutive complete packs. The caller handles `xs.len mod N` remaining lanes.
  for i, v, _ in chunks(xs, V, withTail = false):
    yield (i, v)

iterator packs*[N: static[int]; T: Lane](xs: openArray[T]; V: typedesc[Pack[N, T]]):
    tuple[offset: int, value: Pack[N, T], active: Mask[N]] =
  ## Full packs and at most one zero-padded tail. Offsets count elements, not
  ## bytes. Mask results with `active` if the padding might contribute.
  for i, v, n in chunks(xs, V, withTail = true):
    yield (i, v, V.firstN(n))

iterator mutablePacks[N: static[int]; T: Lane](xs: var openArray[T]; V: typedesc[Pack[N, T]]):
    var Pack[N, T] =
  # The checked var parameter enforces mutability even from an untyped template.
  for i, v, n in chunks(xs, V, withTail = true):
    var current = v
    yield current
    if n == N: xs.store(i, current)
    else: xs.storePart(i, current, n)

template simdMap*[N: static[int]; T: Lane](t: typedesc[Pack[N, T]];
    values: var openArray[T]; item, expression: untyped) {.untyped.} =
  ## The final pack is padded with zeros. Only active lanes are stored.
  for current in mutablePacks(values, t):
    let item = current
    current = expression
