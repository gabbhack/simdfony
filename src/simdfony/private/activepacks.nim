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
