## Multi-span fixed-width lowering. The validated loop index is a block
## offset here. Do not fetch dst unless the expression actually reads it.
import simdfony/vectors

func loopRead*[N: static[int]](V: typedesc[Pack[N, float32]];
    src: openArray[float32]; i: int): Pack[N, float32] {.inline.} =
  if i <= src.len - N: V.load(src, i)
  else: V.loadPart(src, i).value

iterator outputBlocks[N: static[int]](V: typedesc[Pack[N, float32]];
    dst: var openArray[float32]; value: var Pack[N, float32]): int =
  var i = 0
  while i <= dst.len - N:
    yield i
    dst.store(i, value)
    inc i, N
  if i < dst.len:
    yield i
    dst.storePart(i, value, dst.len - i)

template mapInputs*(V, dst, index, expression: untyped) {.untyped.} =
  block:
    var current = zero(V)
    for index in outputBlocks(V, dst, current):
      current = expression
