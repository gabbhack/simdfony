## The iterator owns the traversal, the template only binds the user's
## expression. Keep padding and all offsets out of the predicate.
iterator positionsOf*[N: static[int]; T: Lane](xs: openArray[T]; V: typedesc[Pack[N, T]]; key: T): int =
  let needle = V.splat(key)
  for offset, v, active in xs.packs(V):
    for i in (v.eq(needle) and active).trueLanes:
      yield offset + i

iterator positionsOf*(xs: openArray[byte]; key: byte): int =
  for i in xs.positionsOf(U8s, key): yield i

func emptyMask[N: static[int]; T: Lane](V: typedesc[Pack[N, T]]): Mask[N] {.inline.} =
  default(Mask[N])

type Query = enum findFirst, countMatches, firstMiss

iterator queryPacks[N: static[int]; T: Lane](V: typedesc[Pack[N, T]]; xs: openArray[T];
    query: Query; answer: var int; hits: var Mask[N]): Pack[N, T] =
  answer = if query == countMatches: 0 else: -1
  for offset, value, active in xs.packs(V):
    yield value
    if query == countMatches:
      inc answer, (hits and active).countTrue
    else:
      let selected = if query == firstMiss: not hits else: hits
      let first = (selected and active).firstTrue
      if first >= 0:
        answer = offset + first
        break

template queryBlocks(V, xs, item, predicate, kind: untyped): untyped {.untyped.} =
  block:
    var answer = 0
    var hits = emptyMask(V)
    for step in queryPacks(V, xs, kind, answer, hits):
      let item = step
      hits = predicate
    answer

template simdFindIf*(V, xs, item, predicate: untyped): untyped {.untyped.} =
  queryBlocks(V, xs, item, predicate, findFirst)

template simdCountIf*(V, xs, item, predicate: untyped): untyped {.untyped.} =
  queryBlocks(V, xs, item, predicate, countMatches)

template simdAnyIt*(V, xs, item, predicate: untyped): untyped {.untyped.} =
  system.`<=`(0, queryBlocks(V, xs, item, predicate, findFirst))

template simdAllIt*(V, xs, item, predicate: untyped): untyped {.untyped.} =
  system.`<`(queryBlocks(V, xs, item, predicate, firstMiss), 0)

func compressStore[N: static[int]; T: Lane](dst: var openArray[T]; offset: int;
    v: Pack[N, T]; keep: Mask[N]): int {.inline.} =
  # Exact writes: another invocation of the predicate can observe the suffix.
  if keep.none: return 0
  if keep.all:
    dst.store(offset, v)
    return N
  result = keep.countTrue
  dst.storePart(offset, v.compress(keep), result)

iterator filterPacks[N: static[int]; T: Lane](V: typedesc[Pack[N, T]]; xs: var openArray[T];
    written: var int; hits: var Mask[N]): Pack[N, T] =
  # The current input is already a value. Even with every lane kept,
  # written never overtakes the end of the last loaded block.
  for part in xs.packs(V):
    yield part.value
    inc written, compressStore(xs, written, part.value, hits and part.active)

template simdKeepIf*[N: static[int]; T: Lane](V: typedesc[Pack[N, T]]; xs: var openArray[T]; item, predicate: untyped): untyped {.untyped.} =
  block:
    var written = 0
    var hits = emptyMask(V)
    for step in filterPacks(V, xs, written, hits):
      let item = step
      hits = predicate
    written

func removeByte*(xs: var openArray[byte]; key: byte): int =
  when x86Kernels:
    let n = tryFilter64(xs, key)
    if n >= 0: return n
  # Cheap fallback including inputs shorter than one hardware block. As in
  # the packed loop, written never overtakes the input cursor.
  result = 0
  for i in laneIndices(0, xs.len):
    let v = xs[i]
    if v != key:
      xs[result] = v
      inc result

func removeByte*[N: static[int]](xs: var openArray[byte]; V: typedesc[Pack[N, byte]]; key: byte): int =
  when x86Kernels:
    when N == 64:
      let n = tryFilter64(xs, key)
      if n >= 0: return n
  let needle = V.splat(key)
  simdKeepIf(V, xs, v): v.ne(needle)

# On the pinned compiler an iterator's requires clause does not emit a
# runtime check. Validate the bound arguments before the first yield.
func checkScratch(length, capacity: int) {.inline, requires: length <= capacity.} = discard
func checkMapLengths(source, destination: int) {.inline, requires: source == destination.} = discard

iterator partitionPacks[N: static[int]; T: Lane](V: typedesc[Pack[N, T]]; xs, scratch: var openArray[T];
    written: var int; hits: var Mask[N]): Pack[N, T] =
  checkScratch(xs.len, scratch.len)
  var rejected = 0
  for part in xs.packs(V):
    yield part.value
    inc written, compressStore(xs, written, part.value, hits and part.active)
    inc rejected, compressStore(scratch, rejected, part.value, (not hits) and part.active)
  for i in laneIndices(0, rejected): xs[written+i] = scratch[i]

template simdPartition*(V, xs, scratch, item, predicate: untyped): untyped {.untyped.} =
  block:
    var written = 0
    var hits = emptyMask(V)
    for step in partitionPacks(V, xs, scratch, written, hits):
      let item = step
      hits = predicate
    written

iterator mapIntoPacks[N: static[int]; T: Lane](V: typedesc[Pack[N, T]]; dst: var openArray[T];
    src: openArray[T]; mapped: var Pack[N, T]): Pack[N, T] =
  checkMapLengths(src.len, dst.len)
  for part in src.packs(V):
    yield part.value
    dst.storePart(part.offset, mapped, part.active.countTrue)

template simdMapInto*(V, dst, src, item, expression: untyped) {.untyped.} =
  block:
    var mapped = zero(V)
    for current in mapIntoPacks(V, dst, src, mapped):
      let item = current
      mapped = expression

template simdReduce*(V, xs, initial, acc, item, expression: untyped): untyped {.untyped.} =
  ## One left fold step per nonempty ActivePack, in ascending offset order.
  block:
    var state = initial
    for part in activePacks(xs, V):
      let acc = state
      let item = part
      state = expression
    state
