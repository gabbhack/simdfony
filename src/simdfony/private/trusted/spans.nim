## Base trusted span relationship module.
## Reports spatial relation between two contiguous spans of non-zero-sized types.
## Policy (which relations are permitted for an operation) belongs in `private/validation`.

type SpanRelation* = enum
  spanDisjoint
  spanIdentical
  spanOverlap

func relateRanges(
    pa, pb: uint, lenA, lenB: int, sizeA, sizeB: uint, sameElementSize: bool
): SpanRelation {.inline.} =
  ## Pure overflow-safe byte-range distance comparison following architecture §5.1:
  ## 1. Any empty span is disjoint (including two empty spans at the same address).
  ## 2. Equal start addresses are identical iff element sizes AND lengths match, otherwise overlap.
  ## 3. Earlier span starts before later span; adjacent spans are disjoint.
  ##    Never computes end addresses or multiplies length by element size.
  if system.`<=`(lenA, 0) or system.`<=`(lenB, 0):
    return spanDisjoint
  if system.`==`(pa, pb):
    if sameElementSize and system.`==`(lenA, lenB):
      return spanIdentical
    return spanOverlap
  if system.`<`(pa, pb):
    if system.`<=`(uint(lenA), (pb - pa) div sizeA):
      return spanDisjoint
    return spanOverlap
  else:
    if system.`<=`(uint(lenB), (pa - pb) div sizeB):
      return spanDisjoint
    return spanOverlap

func relateByteRanges*(
    pa, pb: uint, lenA, lenB: int, sizeA, sizeB: uint
): SpanRelation {.inline.} =
  relateRanges(pa, pb, lenA, lenB, sizeA, sizeB, system.`==`(sizeA, sizeB))

func relateAddresses*(
    pa, pb: uint, lenA, lenB: int, elemSize: uint
): SpanRelation {.inline.} =
  ## Pure overflow-safe address distance comparison for equal element sizes.
  relateRanges(pa, pb, lenA, lenB, elemSize, elemSize, true)

func relateRaw*[A, B](a: openArray[A], b: openArray[B]): SpanRelation {.inline.} =
  ## Determines whether two contiguous spans of possibly different non-zero-sized types
  ## are disjoint, identical (same start, element size, and length), or overlapping.
  ## Never takes `addr a[0]` or `addr b[0]` on an empty span.
  when sizeof(A) == 0 or sizeof(B) == 0:
    {.error: "Simdfony: relateRaw requires non-zero element sizes".}
  let lenA = system.len(a)
  let lenB = system.len(b)
  if system.`<=`(lenA, 0) or system.`<=`(lenB, 0):
    return spanDisjoint
  relateByteRanges(
    cast[uint](addr a[0]),
    cast[uint](addr b[0]),
    lenA,
    lenB,
    uint(sizeof(A)),
    uint(sizeof(B)),
  )

func relate*[T](a, b: openArray[T]): SpanRelation {.inline.} =
  ## Determines whether two contiguous spans of `T` are disjoint, identical, or overlapping.
  ## Never takes `addr a[0]` or `addr b[0]` on an empty span.
  when sizeof(T) == 0:
    {.error: "Simdfony: relate requires a non-zero element size".}
  relateRaw(a, b)
