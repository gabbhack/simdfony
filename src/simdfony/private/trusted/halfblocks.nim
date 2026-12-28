## Trusted binary16 conversion and arithmetic boundary.
## Pack helpers use static compiler macros only (zero runtime CPU probing).
## Slice helpers obtain runtime F16C / AVX-512 FP16+VL / NEON / ASIMDHP
## capabilities exclusively from `private/trusted/probe.nim` + `private/facts.nim`.
import std/assertions
import simdfony/private/facts
import simdfony/private/trusted/probe

type HalfOp* = enum
  halfAdd
  halfSub
  halfMul
  halfDiv

const halfHardware* =
  (currentBackend == backendC) and (not flagScalar) and
  (currentArch == archAmd64 or currentArch == archArm64)

when halfHardware:
  func checkedPrefix(n: csize_t, width: int): int {.inline.} =
    if n > csize_t(width):
      failedAssertImpl("Simdfony: invalid-range")
    int(n)

  func rawUnpackStatic(
    src: ptr uint16, dst: ptr float32, n: csize_t
  ): csize_t {.importc: "sf_half_load_static", header: "${path}/half.h".}
  func rawPackStatic(
    src: ptr float32, dst: ptr uint16, n: csize_t
  ): csize_t {.importc: "sf_half_store_static", header: "${path}/half.h".}
  func rawOpStatic(
    a, b, dst: ptr uint16, n: csize_t, op: cint
  ): csize_t {.importc: "sf_half_ops_static", header: "${path}/halfops.h".}

  func rawHalfOpsCompiled(): cint {.
    importc: "sf_half_ops_compiled", header: "${path}/halfops.h"
  .}
  func rawUnpackRuntime(
    src: ptr uint16, dst: ptr float32, n: csize_t
  ): csize_t {.importc: "sf_half_load_f16c", header: "${path}/halfops.h".}
  func rawPackRuntime(
    src: ptr float32, dst: ptr uint16, n: csize_t
  ): csize_t {.importc: "sf_half_store_f16c", header: "${path}/halfops.h".}
  func rawOpRuntime(
    a, b, dst: ptr uint16, n: csize_t, op: cint
  ): csize_t {.importc: "sf_half_ops_runtime", header: "${path}/halfops.h".}

  func unpackStaticPrefix*[N: static[int]](
      src: array[N, uint16], dst: var array[N, float32]
  ): int {.inline.} =
    when N < 4 or N > 64:
      {.error: "unsupported conversion width".}
    var tmp = default(array[N, float32])
    result = checkedPrefix(rawUnpackStatic(addr src[0], addr tmp[0], csize_t(N)), N)
    dst = tmp

  func packStaticPrefix*[N: static[int]](
      src: array[N, float32], dst: var array[N, uint16]
  ): int {.inline.} =
    when N < 4 or N > 64:
      {.error: "unsupported conversion width".}
    var tmp = default(array[N, uint16])
    result = checkedPrefix(rawPackStatic(addr src[0], addr tmp[0], csize_t(N)), N)
    dst = tmp

  func operateStaticPrefix*[N: static[int]](
      a, b: array[N, uint16], dst: var array[N, uint16], op: HalfOp
  ): int {.inline.} =
    when N < 8 or N > 64:
      {.error: "unsupported arithmetic width".}
    var tmp = default(array[N, uint16])
    result = checkedPrefix(
      rawOpStatic(addr a[0], addr b[0], addr tmp[0], csize_t(N), cint(ord(op))), N
    )
    dst = tmp

func conversionsAvailable*(): bool {.inline.} =
  when halfHardware:
    let cpu = probeCpu()
    when currentArch == archAmd64:
      hasF16c(cpu)
    elif currentArch == archArm64:
      hasNeon(cpu)
    else:
      false
  else:
    false

func arithmeticAvailable*(): bool {.inline.} =
  when halfHardware:
    if rawHalfOpsCompiled() == 0:
      return false
    let cpu = probeCpu()
    when currentArch == archAmd64:
      hasAvx512Fp16(cpu)
    elif currentArch == archArm64:
      hasAsimdhp(cpu)
    else:
      false
  else:
    false

func unpackSlicePrefix*(
    dst: var openArray[float32], src: openArray[uint16]
): int {.inline.} =
  when halfHardware:
    if src.len >= 4 and dst.len == src.len and conversionsAvailable():
      return checkedPrefix(
        rawUnpackRuntime(addr src[0], addr dst[0], csize_t(src.len)), src.len
      )
  0

func packSlicePrefix*(
    dst: var openArray[uint16], src: openArray[float32]
): int {.inline.} =
  when halfHardware:
    if src.len >= 4 and dst.len == src.len and conversionsAvailable():
      return checkedPrefix(
        rawPackRuntime(addr src[0], addr dst[0], csize_t(src.len)), src.len
      )
  0

func operateSlicePrefix*(
    dst: var openArray[uint16], a, b: openArray[uint16], op: HalfOp
): int {.inline.} =
  when halfHardware:
    if a.len >= 8 and b.len == a.len and dst.len == a.len and arithmeticAvailable():
      return checkedPrefix(
        rawOpRuntime(addr a[0], addr b[0], addr dst[0], csize_t(a.len), cint(ord(op))),
        a.len,
      )
  0
