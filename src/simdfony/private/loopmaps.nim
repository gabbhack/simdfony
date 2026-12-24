## Multi-span fixed-width lowering. The validated loop index is a block
## offset here. Do not fetch dst unless the expression actually reads it.
import simdfony/vectors
from loopplan import scalarTail

func tailStart*[N: static[int]](V: typedesc[Pack[N, float32]];
    values: openArray[float32]): int {.inline.} =
  # The same largest multiple of N reached by outputBlocks, even for
  # zero-length spans. Never round up or form an end address.
  values.len - values.len mod N

# The entry check proves all inputs have the same extent. Carry the block
# kind from the destination iterator instead of replanning each read. A
# full block still uses the normal checked load on the actual source.
type LoopBlock = tuple[offset: int, full: bool]

func loopRead*[N: static[int]](V: typedesc[Pack[N, float32]];
    src: openArray[float32]; pos: LoopBlock): Pack[N, float32] {.inline.} =
  if pos.full: V.load(src, pos.offset)
  else: V.loadPart(src, pos.offset).value

iterator outputBlocks[N: static[int]](V: typedesc[Pack[N, float32]];
    dst: var openArray[float32]; value: var Pack[N, float32]): LoopBlock =
  var i = 0
  while i <= dst.len - N:
    yield (offset: i, full: true)
    dst.store(i, value)
    inc i, N
  when not scalarTail:
    if i < dst.len:
      yield (offset: i, full: false)
      dst.storePart(i, value, dst.len - i)

template mapInputs*(V, dst, index, expression: untyped) {.untyped.} =
  block:
    var current = zero(V)
    for index in outputBlocks(V, dst, current):
      current = expression
