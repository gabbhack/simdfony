## Iterate over blocks, classify bytes and carry mask state between chunks.
## Active packs exclude padding in the last block.
import std/options
import simdfony/packs
from simdfony/private/lanes import laneIndices
import simdfony/private/validation
import simdfony/private/byte_masks
import simdfony/private/trusted/[bytes, storage]

type
  ActivePack*[N: static[int], T: Lane] = object
    ## Type invariant: `active == Pack[N, T].firstN(k)` for some `k` in `0..N`,
    ## with inactive lanes zeroed. Fields are closed; no constructor accepts an
    ## arbitrary mask as domain.
    value: Pack[N, T]
    active: Mask[N]

  ActiveMask*[N: static[int]] = object
    ## Type invariant: `active == firstN(k)` for some `k` in `0..N`,
    ## and `hits subseteq active`. `default` has `k == 0`.
    hits: Mask[N]
    active: Mask[N]

# Internal domain-preserving constructors. Never accept a raw Mask as domain.
func makeActivePack[N: static[int], T: Lane](
    v: Pack[N, T], k: int
): ActivePack[N, T] {.inline.} =
  let dom = Pack[N, T].firstN(k)
  ActivePack[N, T](value: masked(dom, v), active: dom)

func maskFromPack[N: static[int], T: Lane](
    hits: Mask[N], domain: ActivePack[N, T]
): ActiveMask[N] {.inline.} =
  ActiveMask[N](hits: hits and domain.active, active: domain.active)

func maskFromMask[N: static[int]](
    hits: Mask[N], domain: ActiveMask[N]
): ActiveMask[N] {.inline.} =
  ActiveMask[N](hits: hits and domain.active, active: domain.active)

func activeCount*[N: static[int], T: Lane](part: ActivePack[N, T]): int {.inline.} =
  part.active.countTrue

func activeCount*[N: static[int]](m: ActiveMask[N]): int {.inline.} =
  m.active.countTrue

# Leave i at the start of the tail, without division or an extra traversal.
iterator readFull[N: static[int], T: Lane](
    xs: openArray[T], V: typedesc[Pack[N, T]], i: var int
): Pack[N, T] =
  while system.`<=`(i, system.len(xs) - N):
    yield V.load(xs, i)
    inc i, N

# Snapshot the span descriptor before yielding so rebinding the caller's view
# cannot redirect iteration.
iterator fullPacks*[N: static[int], T: Lane](
    xs: openArray[T], V: typedesc[Pack[N, T]]
): tuple[offset: int, value: Pack[N, T]] =
  ## Consecutive complete packs. The caller handles `xs.len mod N` remaining lanes.
  let span = xs
  var i = 0
  for v in span.readFull(V, i):
    yield (i, v)

iterator paddedPacks*[N: static[int], T: Lane](
    xs: openArray[T], V: typedesc[Pack[N, T]]
): tuple[offset: int, value: Pack[N, T], active: Mask[N]] =
  ## Full packs and at most one zero-padded tail, exposing the active mask explicitly.
  ## Offsets count elements, not bytes.
  let span = xs
  var i = 0
  let full = V.firstN(N)
  for v in span.readFull(V, i):
    yield (i, v, full)
  if system.`<`(i, system.len(span)):
    let (v, n) = V.loadPart(span, i)
    yield (i, v, V.firstN(n))

iterator activePacks*[N: static[int], T: Lane](
    xs: openArray[T], V: typedesc[Pack[N, T]]
): tuple[offset: int, value: ActivePack[N, T]] =
  ## Safe default block reader yielding `(offset, ActivePack)` with a holeless
  ## prefix domain; no yield for empty input.
  let span = xs
  var i = 0
  for v in span.readFull(V, i):
    yield (i, makeActivePack(v, N))
  if system.`<`(i, system.len(span)):
    let (v, n) = V.loadPart(span, i)
    yield (i, makeActivePack(v, n))

func loadChars[N: static[int]](
    V: typedesc[Pack[N, byte]], xs: openArray[char], i: int
): Pack[N, byte] {.inline.} =
  when sizeof(char) != 1:
    {.error: "Simdfony requires 1-byte char".}
  var tmp = default(array[N, byte])
  when accelerateBytes:
    readCharArray(tmp, xs, i)
  else:
    for j in laneIndices(0, N):
      tmp[j] = byte(ord(checkedLane(xs, i + j)))
  V.load(tmp, 0)

func loadCharsPart[N: static[int]](
    V: typedesc[Pack[N, byte]], xs: openArray[char], i: int
): tuple[value: Pack[N, byte], count: int] {.inline.} =
  when sizeof(char) != 1:
    {.error: "Simdfony requires 1-byte char".}
  let left = system.len(xs) - i
  let n = if system.`<`(left, N): left else: N
  var tmp = default(array[N, byte])
  for j in laneIndices(0, n):
    tmp[j] = byte(ord(checkedLane(xs, i + j)))
  (value: V.load(tmp, 0), count: n)

iterator activePacks*[N: static[int]](
    xs: openArray[char], V: typedesc[Pack[N, byte]]
): tuple[offset: int, value: ActivePack[N, byte]] =
  ## Byte view over `openArray[char]` / `string` without allocating or copying
  ## the whole slice.
  when sizeof(char) != 1:
    {.error: "Simdfony requires 1-byte char".}
  let span = xs
  var i = 0
  while system.`<=`(i, system.len(span) - N):
    yield (i, makeActivePack(loadChars(V, span, i), N))
    inc i, N
  if system.`<`(i, system.len(span)):
    let (v, n) = loadCharsPart(V, span, i)
    yield (i, makeActivePack(v, n))

# --- ActivePack comparisons and arithmetic ---

template activeComparison(op: untyped) {.untyped.} =
  func op*[N: static[int], T: Lane](
      a: ActivePack[N, T], b: Pack[N, T]
  ): ActiveMask[N] {.inline.} =
    maskFromPack(op(a.value, b), a)

  func op*[N: static[int], T: Lane](a, b: ActivePack[N, T]): ActiveMask[N] {.inline.} =
    # Intersection of two holeless prefixes firstN(k1) and firstN(k2) is firstN(min(k1, k2)).
    let common = a.active and b.active
    ActiveMask[N](hits: op(a.value, b.value) and common, active: common)

activeComparison(eq)
activeComparison(ne)
activeComparison(lt)
activeComparison(le)
activeComparison(gt)
activeComparison(ge)

func `not`*[N: static[int]](m: ActiveMask[N]): ActiveMask[N] {.inline.} =
  maskFromMask(m.active xor m.hits, m)

# Intersection of two holeless prefix domains is always firstN(min(k1, k2)).
template combineActive(op: untyped) {.untyped.} =
  func op*[N: static[int]](a, b: ActiveMask[N]): ActiveMask[N] {.inline.} =
    let common = a.active and b.active
    ActiveMask[N](hits: op(a.hits, b.hits) and common, active: common)

combineActive(`and`)
combineActive(`or`)
combineActive(`xor`)

func toBitMask*[N: static[int]](m: ActiveMask[N]): uint64 {.inline.} =
  ## Bit i is set for a matching active lane i. Inactive bits are zero.
  m.hits.toBitMask

func any*[N: static[int]](m: ActiveMask[N]): bool {.inline.} =
  m.hits.any
func none*[N: static[int]](m: ActiveMask[N]): bool {.inline.} =
  m.hits.none
func all*[N: static[int]](m: ActiveMask[N]): bool {.inline.} =
  m.hits.toBitMask == m.active.toBitMask
func countTrue*[N: static[int]](m: ActiveMask[N]): int {.inline.} =
  m.hits.countTrue
func firstTrue*[N: static[int]](m: ActiveMask[N]): int {.inline.} =
  m.hits.firstTrue
func lastTrue*[N: static[int]](m: ActiveMask[N]): int {.inline.} =
  m.hits.lastTrue

iterator trueLanes*[N: static[int]](m: ActiveMask[N]): int =
  for i in m.hits.trueLanes:
    yield i

# Byte classification and carry masks

func inSet*[N: static[int], K: static[int]](
    part: ActivePack[N, byte], keys: array[K, byte]
): ActiveMask[N] {.inline.} =
  ## All active bytes belonging to `keys` (K in 1..8, compile-time checked).
  maskFromPack(inSetMask(part.value, keys), part)

func inRange*[N: static[int]](
    part: ActivePack[N, byte], lo, hi: byte
): ActiveMask[N] {.inline.} =
  ## All active bytes with unsigned `lo <= u <= hi`. Rejects `lo > hi` with `invalid-range`.
  requireByteRange(lo, hi)
  maskFromPack(inRangeMask(part.value, lo, hi), part)

func prefixXor*[N: static[int]](
    m: ActiveMask[N], carryIn: bool
): tuple[bits: ActiveMask[N], carryOut: bool] {.inline.} =
  ## At each active position i, equals `carryIn xor m[0] xor ... xor m[i]`.
  ## `carryOut` is evaluated at `k - 1` (or equals `carryIn` when `k == 0`).
  let res = prefixXorBits[N](m.hits.toBitMask, m.active.toBitMask, carryIn)
  (bits: maskFromMask(Pack[N, byte].fromBitMask(res.bits), m), carryOut: res.carryOut)

func oddRunFollowers*[N: static[int]](
    m: ActiveMask[N], carryIn: bool
): tuple[bits: ActiveMask[N], carryOut: bool] {.inline.} =
  ## Marks only the first 0-bit immediately after an odd-length run of 1s.
  ## `carryIn`/`carryOut` track oddness of an unfinished run at the block boundary.
  let res = oddRunFollowersBits[N](m.hits.toBitMask, m.active.toBitMask, carryIn)
  (bits: maskFromMask(Pack[N, byte].fromBitMask(res.bits), m), carryOut: res.carryOut)

# --- ActivePack arithmetic and reductions ---

template activeBinary(op, constraint, fallback: untyped) {.untyped.} =
  func op*[N: static[int], T: constraint](
      a: ActivePack[N, T], b: Pack[N, T]
  ): ActivePack[N, T] {.inline.} =
    let rhs = select(a.active, b, Pack[N, T].splat(T(fallback)))
    ActivePack[N, T](value: masked(a.active, op(a.value, rhs)), active: a.active)

  func op*[N: static[int], T: constraint](
      a: Pack[N, T], b: ActivePack[N, T]
  ): ActivePack[N, T] {.inline.} =
    let lhs = masked(b.active, a)
    let rhs = select(b.active, b.value, Pack[N, T].splat(T(fallback)))
    ActivePack[N, T](value: masked(b.active, op(lhs, rhs)), active: b.active)

  func op*[N: static[int], T: constraint](
      a, b: ActivePack[N, T]
  ): ActivePack[N, T] {.inline.} =
    let common = a.active and b.active
    let lhs = ActivePack[N, T](value: masked(common, a.value), active: common)
    op(lhs, b.value)

activeBinary(`+`, Lane, 0)
activeBinary(`-`, Lane, 0)
activeBinary(`*`, Lane, 0)
activeBinary(`/`, SomeFloat, 1)

func reduceAddOrdered*[N: static[int], T: Lane](part: ActivePack[N, T]): T {.inline.} =
  # Folding a padded +0 can change a lone -0. Use the same one-lane
  # operations as Pack for wrapping and for hostile client overloads.
  let n = part.active.countTrue
  if n == 0:
    return T(0)
  var sum = Pack[1, T].splat(part.value[0])
  when N > 1:
    for i in laneIndices(1, n):
      sum = sum + Pack[1, T].splat(part.value[i])
  sum[0]

func reduceAdd*[N: static[int], T: Lane](part: ActivePack[N, T]): T {.inline.} =
  part.reduceAddOrdered

func reduceAddAs*[N: static[int], T, U: SomeInteger](
    A: typedesc[U], part: ActivePack[N, T]
): U {.inline.} =
  reduceAddAs(A, masked(part.active, part.value))

template activeExtremum(op: untyped) {.untyped.} =
  func op*[N: static[int], T: Lane](part: ActivePack[N, T]): Option[T] {.inline.} =
    if part.active.none:
      return options.none[T]()
    # Repeating the first lane cannot affect a left-biased min or max,
    # including a NaN in that position or a tie between signed zeros.
    let first = Pack[N, T].splat(part.value[0])
    some(op(select(part.active, part.value, first)))

activeExtremum(reduceMin)
activeExtremum(reduceMax)

# --- Block algorithms ---

iterator positionsOf*[N: static[int], T: Lane](
    xs: openArray[T], V: typedesc[Pack[N, T]], key: T
): int =
  let needle = V.splat(key)
  for offset, part in xs.activePacks(V):
    for i in part.eq(needle).trueLanes:
      yield offset + i

iterator positionsOf*[N: static[int]](
    xs: openArray[char], V: typedesc[Pack[N, byte]], key: byte
): int =
  let needle = V.splat(key)
  for offset, part in xs.activePacks(V):
    for i in part.eq(needle).trueLanes:
      yield offset + i

iterator mutablePacks[N: static[int], T: Lane](
    xs: var openArray[T], V: typedesc[Pack[N, T]]
): var Pack[N, T] =
  var i = 0
  for v in xs.readFull(V, i):
    var current = v
    yield current
    xs.store(i, current)
  if system.`<`(i, system.len(xs)):
    var tail = V.loadPart(xs, i)
    yield tail.value
    xs.storePart(i, tail.value, tail.count)

template mapBlocks*[N: static[int], T: Lane](
    t: typedesc[Pack[N, T]], values: var openArray[T], item, expression: untyped
) {.untyped.} =
  ## Transform each nonempty block in place; the final block is zero-padded and
  ## only active lanes are written back.
  for current in mutablePacks(values, t):
    let item = current
    current = expression

func emptyMask[N: static[int], T: Lane](V: typedesc[Pack[N, T]]): Mask[N] {.inline.} =
  default(Mask[N])

type BlockQuery = enum
  queryFindFirst
  queryCountMatches
  queryFirstMiss

iterator queryPacks[N: static[int], T: Lane](
    V: typedesc[Pack[N, T]],
    xs: openArray[T],
    query: BlockQuery,
    answer: var int,
    hits: var Mask[N],
): Pack[N, T] =
  answer = if query == queryCountMatches: 0 else: -1
  for offset, value, active in xs.paddedPacks(V):
    yield value
    if query == queryCountMatches:
      inc answer, (hits and active).countTrue
    else:
      let selected =
        if query == queryFirstMiss:
          not hits
        else:
          hits
      let first = (selected and active).firstTrue
      if system.`<=`(0, first):
        answer = offset + first
        break

template runBlockQuery(V, xs, item, predicate, kind: untyped): untyped {.untyped.} =
  block:
    var answer = 0
    var hits = emptyMask(V)
    for step in queryPacks(V, xs, kind, answer, hits):
      let item = step
      hits = predicate
    answer

template findBlocks*(V, xs, item, predicate: untyped): untyped {.untyped.} =
  runBlockQuery(V, xs, item, predicate, queryFindFirst)

template countBlocks*(V, xs, item, predicate: untyped): untyped {.untyped.} =
  runBlockQuery(V, xs, item, predicate, queryCountMatches)

template anyBlocks*(V, xs, item, predicate: untyped): untyped {.untyped.} =
  system.`<=`(0, runBlockQuery(V, xs, item, predicate, queryFindFirst))

template allBlocks*(V, xs, item, predicate: untyped): untyped {.untyped.} =
  system.`<`(runBlockQuery(V, xs, item, predicate, queryFirstMiss), 0)

func compressStore[N: static[int], T: Lane](
    dst: var openArray[T], offset: int, v: Pack[N, T], keep: Mask[N]
): int {.inline.} =
  # Exact writes: subsequent predicate invocations may observe the suffix.
  if keep.none:
    return 0
  if keep.all:
    dst.store(offset, v)
    return N
  result = keep.countTrue
  dst.storePart(offset, v.compress(keep), result)

iterator filterPacks[N: static[int], T: Lane](
    V: typedesc[Pack[N, T]], xs: var openArray[T], written: var int, hits: var Mask[N]
): Pack[N, T] =
  for part in xs.paddedPacks(V):
    yield part.value
    inc written, compressStore(xs, written, part.value, hits and part.active)

template keepBlocks*[N: static[int], T: Lane](
    V: typedesc[Pack[N, T]], xs: var openArray[T], item, predicate: untyped
): untyped {.untyped.} =
  block:
    var written = 0
    var hits = emptyMask(V)
    for step in filterPacks(V, xs, written, hits):
      let item = step
      hits = predicate
    written

iterator partitionPacks[N: static[int], T: Lane](
    V: typedesc[Pack[N, T]],
    xs, scratch: var openArray[T],
    written: var int,
    hits: var Mask[N],
): Pack[N, T] =
  # Validate capacity FIRST (`scratch-short`), then strict disjointness of the
  # ENTIRE `scratch` (`span-overlap`), BEFORE any callback or write.
  requireScratch(xs, scratch)
  var rejected = 0
  for part in xs.paddedPacks(V):
    yield part.value
    inc written, compressStore(xs, written, part.value, hits and part.active)
    inc rejected,
      compressStore(scratch, rejected, part.value, (not hits) and part.active)
  for i in laneIndices(0, rejected):
    xs[written + i] = scratch[i]

template partitionBlocks*(
    V, xs, scratch, item, predicate: untyped
): untyped {.untyped.} =
  block:
    var written = 0
    var hits = emptyMask(V)
    for step in partitionPacks(V, xs, scratch, written, hits):
      let item = step
      hits = predicate
    written

iterator mapIntoPacks[N: static[int], T: Lane](
    V: typedesc[Pack[N, T]],
    dst: var openArray[T],
    src: openArray[T],
    mapped: var Pack[N, T],
): Pack[N, T] =
  # Validate equal lengths FIRST (`length-mismatch`), then strict disjointness
  # (`span-overlap`), BEFORE any callback or write.
  requireDisjoint(dst, src)
  for part in src.paddedPacks(V):
    yield part.value
    dst.storePart(part.offset, mapped, part.active.countTrue)

template mapBlocksInto*(V, dst, src, item, expression: untyped) {.untyped.} =
  block:
    var mapped = zero(V)
    for current in mapIntoPacks(V, dst, src, mapped):
      let item = current
      mapped = expression

# Keep each iterator name unique so Nimony binds it before template expansion.
iterator foldPacks[N: static[int], T: Lane](
    xs: openArray[T], V: typedesc[Pack[N, T]]
): ActivePack[N, T] =
  for _, part in activePacks(xs, V):
    yield part

iterator foldChars[N: static[int]](
    xs: openArray[char], V: typedesc[Pack[N, byte]]
): ActivePack[N, byte] =
  for _, part in activePacks(xs, V):
    yield part

iterator foldItems[N: static[int], T: Lane, U](
    xs: openArray[U], V: typedesc[Pack[N, T]]
): ActivePack[N, T] {.untyped.} =
  when U is char:
    for part in foldChars(xs, V):
      yield part
  else:
    for part in foldPacks(xs, V):
      yield part

template foldBlocks*(
    V, xs, initial, acc, item, expression: untyped
): untyped {.untyped.} =
  ## One left fold step per nonempty ActivePack, in ascending offset order.
  block:
    var state = initial
    for part in foldItems(xs, V):
      let acc = state
      let item = part
      state = expression
    state
