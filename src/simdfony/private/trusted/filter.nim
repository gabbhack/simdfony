## Gateway trusted module for whole-span byte filtering (§4.2, §7.6–7.7).
##
## Single owner of the six x86-64 AVX-512 VBMI2 `importc` calls and their
## non-generic `{.noinline.}` wrappers (`callEq`..`callGe`). Never exports
## the hardware calls directly, never uses `emit` to force symbols, and never
## invokes a `static` C helper directly from a generic instantiated in client
## modules.
import std/assertions
import simdfony/[execution, byte_types]
import simdfony/private/[facts, plan, filterloops]
import simdfony/private/trusted/probe

when hasMultiX86:
  func rawKeepEq(
    p: ptr byte, n: csize_t, key: byte
  ): csize_t {.importc: "sf_keep_eq", header: "${path}/filter.h".}
  func rawKeepNe(
    p: ptr byte, n: csize_t, key: byte
  ): csize_t {.importc: "sf_keep_ne", header: "${path}/filter.h".}
  func rawKeepLt(
    p: ptr byte, n: csize_t, key: byte
  ): csize_t {.importc: "sf_keep_lt", header: "${path}/filter.h".}
  func rawKeepLe(
    p: ptr byte, n: csize_t, key: byte
  ): csize_t {.importc: "sf_keep_le", header: "${path}/filter.h".}
  func rawKeepGt(
    p: ptr byte, n: csize_t, key: byte
  ): csize_t {.importc: "sf_keep_gt", header: "${path}/filter.h".}
  func rawKeepGe(
    p: ptr byte, n: csize_t, key: byte
  ): csize_t {.importc: "sf_keep_ge", header: "${path}/filter.h".}

  func callEq(xs: var openArray[byte], key: byte): int {.noinline.} =
    let n = system.len(xs)
    if system.`<`(n, filterBlockBytes):
      return finishFilter[byteEq](xs, key, 0, 0)
    let kept = rawKeepEq(addr xs[0], csize_t(n), key)
    if kept > csize_t(n):
      failedAssertImpl("Simdfony: invalid-range")
    int(kept)

  func callNe(xs: var openArray[byte], key: byte): int {.noinline.} =
    let n = system.len(xs)
    if system.`<`(n, filterBlockBytes):
      return finishFilter[byteNe](xs, key, 0, 0)
    let kept = rawKeepNe(addr xs[0], csize_t(n), key)
    if kept > csize_t(n):
      failedAssertImpl("Simdfony: invalid-range")
    int(kept)

  func callLt(xs: var openArray[byte], key: byte): int {.noinline.} =
    let n = system.len(xs)
    if system.`<`(n, filterBlockBytes):
      return finishFilter[byteLt](xs, key, 0, 0)
    let kept = rawKeepLt(addr xs[0], csize_t(n), key)
    if kept > csize_t(n):
      failedAssertImpl("Simdfony: invalid-range")
    int(kept)

  func callLe(xs: var openArray[byte], key: byte): int {.noinline.} =
    let n = system.len(xs)
    if system.`<`(n, filterBlockBytes):
      return finishFilter[byteLe](xs, key, 0, 0)
    let kept = rawKeepLe(addr xs[0], csize_t(n), key)
    if kept > csize_t(n):
      failedAssertImpl("Simdfony: invalid-range")
    int(kept)

  func callGt(xs: var openArray[byte], key: byte): int {.noinline.} =
    let n = system.len(xs)
    if system.`<`(n, filterBlockBytes):
      return finishFilter[byteGt](xs, key, 0, 0)
    let kept = rawKeepGt(addr xs[0], csize_t(n), key)
    if kept > csize_t(n):
      failedAssertImpl("Simdfony: invalid-range")
    int(kept)

  func callGe(xs: var openArray[byte], key: byte): int {.noinline.} =
    let n = system.len(xs)
    if system.`<`(n, filterBlockBytes):
      return finishFilter[byteGe](xs, key, 0, 0)
    let kept = rawKeepGe(addr xs[0], csize_t(n), key)
    if kept > csize_t(n):
      failedAssertImpl("Simdfony: invalid-range")
    int(kept)

func keepBytesImpl*[op: static[ByteCmp]](
    exec: Execution, xs: var openArray[byte], key: byte
): int =
  ## Dispatches once per span via `plan.chooseFilter`.
  ## Zero CPU probes on `len < 64`, `reference`, `max128`, `max256`, non-x86, or scalar builds.
  when hasMultiX86:
    let n = system.len(xs)
    if needsFilterProbe(currentBuild, exec, n):
      let cpu = probeCpu()
      if chooseFilter(currentBuild, cpu, exec, n) == filterVbmi2x64:
        when op == byteEq:
          return callEq(xs, key)
        elif op == byteNe:
          return callNe(xs, key)
        elif op == byteLt:
          return callLt(xs, key)
        elif op == byteLe:
          return callLe(xs, key)
        elif op == byteGt:
          return callGt(xs, key)
        else:
          return callGe(xs, key)
  else:
    discard exec
  finishFilter[op](xs, key, 0, 0)
