## Fixed logical packs. Lane zero is always the element at the lowest address.
## N is the number of lanes (1..64), never a byte count. default is all-zero.
import std/[math, assertions]
from simdfony/private/lanes import laneIndices
import simdfony/private/[accelerate, bitcount]
when nativeWords: import simdfony/private/wordbytes
when arkhamSse2: import simdfony/private/arkbytes

# Constrain storage at instantiation, including default(Pack/Mask) and
# constructors that never call lanes(). Nimony rejects even valid integer
# literals with a static[range[1..64]] generic parameter on this revision.
template checkedLanes(n: untyped): int {.untyped.} =
  when n < 1 or n > 64: {.error: "Simdfony supports 1..64 lanes".}
  n

type
  Lane* = uint8 | int8 | uint16 | int16 | uint32 | int32 | uint64 | int64 | float32 | float64
  Pack*[N: static[int]; T: Lane] = object
    data: array[checkedLanes(N), T]
  Mask*[N: static[int]] = object
    when checkedLanes(N) > 0:
      bits: uint64

include private/aliases
include private/masks
include private/memory
include private/operators
include private/arithmetic
include private/reorder
