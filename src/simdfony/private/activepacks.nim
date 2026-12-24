## Read-only comparisons that cannot accidentally count zero padding. For raw
## lanes, offsets or cross-lane arithmetic use the explicit `packs` iterator.

type
  ActivePack*[N: static[int]; T: Lane] = object
    value: Pack[N, T]
    active: Mask[N]
  ActiveMask*[N: static[int]] = object
    # hits is always a subset of active. In particular, not must not turn a
    # padded lane into a match. Keep both masks private, even for empty values.
    hits, active: Mask[N]

iterator activePacks*[N: static[int]; T: Lane](xs: openArray[T]; V: typedesc[Pack[N, T]]): ActivePack[N, T] =
  ## Same view snapshot and tail handling as packs; no yield for empty input.
  for part in xs.packs(V):
    yield ActivePack[N, T](value: part.value, active: part.active)

template activeComparison(op: untyped) {.untyped.} =
  func op*[N: static[int]; T: Lane](a: ActivePack[N, T]; b: Pack[N, T]): ActiveMask[N] {.inline.} =
    ActiveMask[N](hits: op(a.value, b) and a.active, active: a.active)

activeComparison(eq)
activeComparison(ne)
activeComparison(lt)
activeComparison(le)
activeComparison(gt)
activeComparison(ge)

func `not`*[N: static[int]](m: ActiveMask[N]): ActiveMask[N] {.inline.} =
  ActiveMask[N](hits: m.active xor m.hits, active: m.active)

# If two blocks have different tail lengths, only compare/combine lanes that
# exist in both. The result retains this domain for subsequent complements.
template combine(op: untyped) {.untyped.} =
  func op*[N: static[int]](a, b: ActiveMask[N]): ActiveMask[N] {.inline.} =
    let common = a.active and b.active
    ActiveMask[N](hits: op(a.hits, b.hits) and common, active: common)

combine(`and`)
combine(`or`)
combine(`xor`)

func any*[N: static[int]](m: ActiveMask[N]): bool {.inline.} = m.hits.any
func none*[N: static[int]](m: ActiveMask[N]): bool {.inline.} = m.hits.none
func all*[N: static[int]](m: ActiveMask[N]): bool {.inline.} = m.hits.toBitMask == m.active.toBitMask
func countTrue*[N: static[int]](m: ActiveMask[N]): int {.inline.} = m.hits.countTrue
func firstTrue*[N: static[int]](m: ActiveMask[N]): int {.inline.} = m.hits.firstTrue
func lastTrue*[N: static[int]](m: ActiveMask[N]): int {.inline.} = m.hits.lastTrue

iterator trueLanes*[N: static[int]](m: ActiveMask[N]): int =
  for i in m.hits.trueLanes: yield i

# Express neutral operands for padding. This specifies lane values, not
# instruction order: optimizers may still evaluate inactive FP operations.
template activeBinary(op, constraint, fallback: untyped) {.untyped.} =
  func op*[N: static[int]; T: constraint](a: ActivePack[N, T]; b: Pack[N, T]): ActivePack[N, T] {.inline.} =
    let rhs = select(a.active, b, Pack[N, T].splat(T(fallback)))
    ActivePack[N, T](value: op(a.value, rhs), active: a.active)

  func op*[N: static[int]; T: constraint](a: Pack[N, T]; b: ActivePack[N, T]): ActivePack[N, T] {.inline.} =
    let lhs = masked(b.active, a)
    let rhs = select(b.active, b.value, Pack[N, T].splat(T(fallback)))
    ActivePack[N, T](value: op(lhs, rhs), active: b.active)

  func op*[N: static[int]; T: constraint](a, b: ActivePack[N, T]): ActivePack[N, T] {.inline.} =
    let common = a.active and b.active
    let lhs = ActivePack[N, T](value: masked(common, a.value), active: common)
    op(lhs, b.value)

activeBinary(`+`, Lane, 0)
activeBinary(`-`, Lane, 0)
activeBinary(`*`, Lane, 0)
activeBinary(`/`, SomeFloat, 1)

func reduceAddOrdered*[N: static[int]; T: Lane](part: ActivePack[N, T]): T {.inline.} =
  # Folding a padded +0 can change a lone -0. Use the same one-lane
  # operations as Pack for wrapping and for hostile client overloads.
  let n = part.active.countTrue
  if n == 0: return T(0)
  var sum = Pack[1, T].splat(part.value[0])
  when N > 1: # Nimony checks even unreachable indexed expressions.
    for i in laneIndices(1, n): sum = sum + Pack[1, T].splat(part.value[i])
  sum[0]

func reduceAdd*[N: static[int]; T: Lane](part: ActivePack[N, T]): T {.inline.} =
  part.reduceAddOrdered

func reduceAddAs*[N: static[int]; T, U: SomeInteger](A: typedesc[U]; part: ActivePack[N, T]): U {.inline.} =
  reduceAddAs(A, masked(part.active, part.value))

template activeExtremum(op: untyped) {.untyped.} =
  func op*[N: static[int]; T: Lane](part: ActivePack[N, T]): Option[T] {.inline.} =
    if part.active.none: return options.none[T]()
    # Repeating the first lane cannot affect a left-biased min or max,
    # including a NaN in that position or a tie between signed zeros.
    let first = Pack[N, T].splat(part.value[0])
    some(op(select(part.active, part.value, first)))

activeExtremum(reduceMin)
activeExtremum(reduceMax)
