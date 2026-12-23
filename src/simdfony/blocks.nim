## Read-only block iterators and in-place lane-local transforms.
import simdfony/vectors

iterator fullPacks*[N: static[int]; T: Lane](xs: openArray[T]; V: typedesc[Pack[N, T]]):
    tuple[offset: int, value: Pack[N, T]] =
  ## Consecutive complete packs. The caller handles `xs.len mod N` remaining lanes.
  var i = 0
  while i <= xs.len - N:
    yield (i, V.load(xs, i))
    inc i, N

iterator packs*[N: static[int]; T: Lane](xs: openArray[T]; V: typedesc[Pack[N, T]]):
    tuple[offset: int, value: Pack[N, T], active: Mask[N]] =
  ## Full packs and at most one zero-padded tail. Offsets count elements, not
  ## bytes. Mask results with `active` if the padding might contribute.
  let full = V.firstN(N)
  for i, v in xs.fullPacks(V):
    yield (i, v, full)
  let n = xs.len mod N
  if n != 0:
    let i = xs.len - n
    let tail = V.loadPart(xs, i)
    yield (i, tail.value, V.firstN(n))

# A var parameter on an untyped template alone does not enforce mutability.
func mutableSpan[T](values: var openArray[T]): openArray[T] {.inline.} = values

# Keep bounds, comparisons and progress in checked code. `expression` must
# still expand in the calling scope so that it can refer to `item`.
func hasBlock[T](xs: openArray[T]; start, width: int): bool {.inline.} =
  start <= xs.len - width

func advanceBlock(start: var int; width: int) {.inline.} = inc start, width

template simdMap*[N: static[int]; T: Lane](t: typedesc[Pack[N, T]];
    values: var openArray[T]; item, expression: untyped) {.untyped.} =
  ## The final pack is padded with zeros. Only active lanes are stored.
  block:
    var span: openArray[T] = mutableSpan(values)
    let width = lanes(t)
    var i = 0
    while hasBlock(span, i, width):
      let item = load(t, span, i)
      let outBlock: Pack[N, T] = expression
      store(span, i, outBlock)
      advanceBlock(i, width)
    if hasBlock(span, i, 1):
      let part = loadPart(t, span, i)
      let item = part.value
      let outBlock: Pack[N, T] = expression
      storePart(span, i, outBlock, part.count)
