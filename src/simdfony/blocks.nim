## Block-wise transforms. `expression` must be lane-local: the final pack
## is padded with zeros, and only its active lanes are stored.
import simdfony/vectors

# A var parameter on an untyped template alone does not enforce mutability.
func mutableSpan[T](values: var openArray[T]): openArray[T] {.inline.} = values

# Keep bounds, comparisons and progress in checked code. `expression` must
# still expand in the calling scope so that it can refer to `item`.
func hasBlock[T](xs: openArray[T]; start, width: int): bool {.inline.} =
  start <= xs.len - width

func advanceBlock(start: var int; width: int) {.inline.} = inc start, width

template simdMap*[N: static[int]; T: Lane](t: typedesc[Pack[N, T]];
    values: var openArray[T]; item, expression: untyped) {.untyped.} =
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
