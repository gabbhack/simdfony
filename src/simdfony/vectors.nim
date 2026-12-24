## Fixed logical packs. Lane zero is always the element at the lowest address.
## N is the number of lanes (1..64), never a byte count. default is all-zero.
import std/[math, assertions]
import simdfony/private/[accelerate, lanes]
import simdfony/private/trusted/[bits, bitcount, storage]
export Lane
when accelerateBytes: import simdfony/private/trusted/bytes
when nativeWords: import simdfony/private/trusted/wordbytes
when arkhamSse2: import simdfony/private/trusted/arkbytes

# Constrain storage at instantiation, including default(Pack/Mask) and
# constructors that never call lanes(). Nimony rejects even valid integer
# literals with a static[range[1..64]] generic parameter on this revision.
template checkedLanes(n: untyped): int {.untyped.} =
  when n < 1 or n > 64: {.error: "Simdfony supports 1..64 lanes".}
  n

type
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
