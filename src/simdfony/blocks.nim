## Block-wise transforms. `expression` must be lane-local: the final pack
## is padded with zeros, and only its active lanes are stored.
import simdfony/vectors

# A var parameter on an untyped template alone does not enforce mutability.
func mutableSpan[T](values: var openArray[T]): openArray[T] {.inline.} = values

template simdMap*[N: static[int]; T: Lane](t: typedesc[Pack[N, T]];
    values: var openArray[T]; item, expression: untyped) {.untyped.} =
  block:
    var span: openArray[T] = mutableSpan(values)
    let size = system.len(span)
    let width = lanes(t)
    var i = 0
    while i <= size - width:
      let item = load(t, span, i)
      let outBlock: Pack[N, T] = expression
      store(span, i, outBlock)
      i += width
    if i < size:
      let part = loadPart(t, span, i)
      let item = part.value
      let outBlock: Pack[N, T] = expression
      storePart(span, i, outBlock, part.count)
