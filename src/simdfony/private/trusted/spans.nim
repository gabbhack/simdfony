## Base trusted span relationship module.
## Reports spatial relation between two contiguous spans of the same non-zero-sized type.
## Policy (which relations are permitted for an operation) belongs in `private/validation`.

type SpanRelation* = enum
  disjoint
  identical
  overlap

func relateAddresses*(pa, pb: uint; lenA, lenB: int; elemSize: uint): SpanRelation {.inline.} =
  ## Pure overflow-safe address distance comparison following architecture §5.1:
  ## 1. Any empty span is disjoint (including two empty spans at the same address).
  ## 2. Equal start addresses are identical iff lengths match, otherwise overlap.
  ## 3. Earlier span starts before later span; adjacent spans are disjoint.
  ##    Never computes end addresses or multiplies length by element size.
  if system.`<=`(lenA, 0) or system.`<=`(lenB, 0):
    return disjoint
  if system.`==`(pa, pb):
    if system.`==`(lenA, lenB): return identical
    return overlap
  if system.`<`(pa, pb):
    if system.`<=`(uint(lenA), (pb - pa) div elemSize): return disjoint
    return overlap
  else:
    if system.`<=`(uint(lenB), (pa - pb) div elemSize): return disjoint
    return overlap

func relate*[T](a, b: openArray[T]): SpanRelation {.inline.} =
  ## Determines whether two contiguous spans of `T` are disjoint, identical, or overlapping.
  ## Never takes `addr a[0]` or `addr b[0]` on an empty span.
  when sizeof(T) == 0:
    {.error: "Simdfony: relate requires a non-zero element size".}
  let lenA = system.len(a)
  let lenB = system.len(b)
  if system.`==`(lenA, 0) or system.`==`(lenB, 0):
    return disjoint
  relateAddresses(cast[uint](addr a[0]), cast[uint](addr b[0]),
                  lenA, lenB, uint(sizeof(T)))
