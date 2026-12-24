## Fixed logical packs. Lane zero is always the element at the lowest address.
## N is the number of lanes (1..64), never a byte count. default is all-zero.
import std/[math, assertions, options]
import simdfony/private/accelerate
import simdfony/private/lanes as laneTypes
import simdfony/private/trusted/[bits, bitcount, storage]
const compactHardware = not defined(nimNativeBackend) and not defined(simdfonyScalar) and
  (defined(amd64) or defined(arm64) or (defined(riscv64) and scalableKernels))
when compactHardware: import simdfony/private/trusted/compact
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
  # Re-exporting the private symbol makes qualified Lane ambiguous when
  # vectors and a facade are imported together on the pinned Nimony.
  Lane* = laneTypes.Lane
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
