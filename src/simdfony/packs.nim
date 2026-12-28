## Fixed logical packs and canonical lane masks.
## Lane zero is always the element at the lowest address. N is the number of
## lanes (1..64), never a byte count. `default` is all-zero.
## Ordinary value operations perform zero runtime CPU probing.
import std/[math, options]
import simdfony/private/lanes as laneTypes
from simdfony/private/lanes import laneIndices
import simdfony/private/validation
import simdfony/private/trusted/[bits, bitcount, storage, bytes, wordbytes, compact]

# Constrain storage at instantiation, including default(Pack/Mask) and
# constructors that never call lanes(). Nimony rejects even valid integer
# literals with a static[range[1..64]] generic parameter on this revision.
template checkedLanes(n: untyped): int {.untyped.} =
  when n < 1 or n > 64:
    {.error: "Simdfony supports 1..64 lanes".}
  n

# Concrete module-bound wrappers over validation.nim: immune to hostile client
# overloads and active even under -d:noAssertions (§5.1, §5.2).
func validFullRange(i, length, width: int): bool {.inline.} =
  isOk(checkRange(length, i, width))

func validPartLoad(i, length: int): bool {.inline.} =
  isOk(checkFirst(length, i))

func validPartStore(i, length, n, width: int): bool {.inline.} =
  isOk(checkPartStore(length, i, n, width))

func validIndex(i, limit: int): bool {.inline.} =
  isOk(checkIndex(limit, i))

func validSecondIndex(i, width: int): bool {.inline.} =
  system.`<=`(width, i) and system.`<`(i, 2 * width)

type
  # Re-exporting the private symbol makes qualified Lane ambiguous when
  # packs and another module are imported together on the pinned Nimony.
  Lane* = laneTypes.Lane
  Pack*[N: static[int], T: Lane] = object
    data: array[checkedLanes(N), T]

  Mask*[N: static[int]] = object
    when checkedLanes(N) > 0:
      bits: uint64

include private/values/aliases
include private/values/masks
include private/values/memory
include private/values/operators
include private/values/arithmetic
include private/values/reorder
