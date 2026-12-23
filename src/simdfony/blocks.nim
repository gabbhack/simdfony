## Block-wise transforms. `expression` must be lane-local: the final pack
## is padded with zeros, and only its active lanes are stored.
import simdfony/vectors

template simdMap*[N: static[int]; T: Lane](t: typedesc[Pack[N, T]];
    values: var openArray[T]; item, expression: untyped) {.untyped.} =
  block:
    var span: openArray[T] = values
    let width = lanes(t)
    var i = 0
    while i <= span.len - width:
      let item = load(t, span, i)
      let outBlock = expression
      store(span, i, outBlock)
      i += width
    if i < span.len:
      let part = loadPart(t, span, i)
      let item = part.value
      let outBlock = expression
      storePart(span, i, outBlock, part.count)
