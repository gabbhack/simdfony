## Only ordinary arrays and enums cross the checked side of this module.
## Source and destination storage are disjoint at the C call (fresh output).
import std/assertions

type HalfOp* = enum halfAdd, halfSub, halfMul, halfDiv
const
  halfBlocks* = not defined(nimNativeBackend) and not defined(simdfonyScalar) and
    (defined(arm64) or (defined(amd64) and (defined(simdfonyV3) or defined(simdfonyV4))))
  canCheckHalf* = not defined(nimNativeBackend) and not defined(simdfonyScalar) and
    (defined(amd64) or defined(arm64))

when halfBlocks or canCheckHalf:
  func checkedCount(n: csize_t; width: int): int {.inline.} =
    if n > csize_t(width): failedAssertImpl("Simdfony: invalid FP16 prefix")
    int(n)

when halfBlocks:
  func rawUnpack(src: ptr uint16; dst: ptr float32; n: csize_t): csize_t
    {.importc: "sf_half_load", header: "${path}/half.h".}
  func rawPack(src: ptr float32; dst: ptr uint16; n: csize_t): csize_t
    {.importc: "sf_half_store", header: "${path}/half.h".}
  func unpackPrefix*[N: static[int]](src: array[N, uint16]; dst: var array[N, float32]): int {.inline.} =
    when N < 4 or N > 64: {.error: "unsupported conversion width".}
    var tmp = default(array[N, float32])
    result = checkedCount(rawUnpack(addr src[0], addr tmp[0], csize_t(N)), N)
    dst = tmp
  func packPrefix*[N: static[int]](src: array[N, float32]; dst: var array[N, uint16]): int {.inline.} =
    when N < 4 or N > 64: {.error: "unsupported conversion width".}
    var tmp = default(array[N, uint16])
    result = checkedCount(rawPack(addr src[0], addr tmp[0], csize_t(N)), N)
    dst = tmp

when canCheckHalf:
  func hasHalfOps(): cint {.importc: "sf_has_half_ops", header: "${path}/halfops.h".}
  func rawOp(a, b, dst: ptr uint16; n: csize_t; op: cint): csize_t
    {.importc: "sf_half_ops", header: "${path}/halfops.h".}
func hardwareAvailable*(): bool {.inline.} =
  when canCheckHalf: hasHalfOps() != 0
  else: false

when canCheckHalf:
  func operatePrefix*[N: static[int]](a, b: array[N, uint16]; dst: var array[N, uint16]; op: HalfOp): int {.inline.} =
    when N < 8 or N > 64: {.error: "unsupported arithmetic width".}
    if not hardwareAvailable(): return 0
    var tmp = default(array[N, uint16])
    result = checkedCount(rawOp(addr a[0], addr b[0], addr tmp[0], csize_t(N), cint(ord(op))), N)
    dst = tmp
