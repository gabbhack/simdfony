## The ten arithmetic lane types and a concrete, module-bound index iterator.
## `char` is deliberately excluded from `Lane`.
type Lane* =
  uint8 | int8 | uint16 | int16 | uint32 | int32 | uint64 | int64 | float32 | float64

# Nimony's generic `..<` can resolve its `<` in the instantiating client.
# Use a concrete, module-bound comparison and keep the range proof for `[]`.
iterator laneIndices*(
    first, limit: int
): int {.inline, ensures: first <= result and result < limit.} =
  var i = first
  while system.`<`(i, limit):
    yield i
    inc i
