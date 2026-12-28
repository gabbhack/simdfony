## Low-level trusted helpers for simdLoop:
## - x86-64 C multi-target function specialization attributes (AVX2 / AVX-512)
## - Arm64 SVE and RISC-V RVV scalable loop register helpers
##
## Sizeless C register types remain strictly local inside generated loop bodies:
## never place them in a Pack, return them from a proc, or pass them through an ABI.
## Imports ONLY std/assertions and private/facts (no plan, execution, or public modules).
import std/assertions
import simdfony/private/facts

when hasMultiX86 or defined(nimonyPlugin):
  var midTarget* {.importc: "SF_LOOP_MID", header: "${path}/looptargets.h".}: cstring
  var wideTarget* {.importc: "SF_LOOP_WIDE", header: "${path}/looptargets.h".}: cstring

# A redeclaration after the forward declaration attaches the C target attribute
# without needing a literal spelling of Nimony's mangled symbol name.
template specializeTarget*(name, target: untyped) {.untyped.} =
  {.
    emit: [
      "extern __typeof__(", name, ") ", name, " __attribute__((target(", target, ")));"
    ]
  .}

when flagScalable or defined(nimonyPlugin):
  when defined(arm64):
    var scalableLoopTarget {.importc: "SF_LOOP_TARGET", header: "${path}/loopops.h".}:
      cstring
  type ScalableReg* {.importc: "sf_lanes_f32", header: "${path}/loopops.h", bycopy.} = object
  func rawStep(left: int): int {.importc: "sf_step", header: "${path}/loopops.h".}
  func sfVlRead(
    n: int, src: ptr float32
  ): ScalableReg {.importc: "sf_read", header: "${path}/loopops.h".}
  func sfVlWrite(
    n: int, dst: ptr float32, v: ScalableReg
  ) {.importc: "sf_write", header: "${path}/loopops.h".}
  func vlFill*(
    n: int, x: float32
  ): ScalableReg {.importc: "sf_fill", header: "${path}/loopops.h".}
  func vlPlus*(
    n: int, a, b: ScalableReg
  ): ScalableReg {.importc: "sf_plus", header: "${path}/loopops.h".}
  func vlMinus*(
    n: int, a, b: ScalableReg
  ): ScalableReg {.importc: "sf_minus", header: "${path}/loopops.h".}
  func vlTimes*(
    n: int, a, b: ScalableReg
  ): ScalableReg {.importc: "sf_times", header: "${path}/loopops.h".}
  func vlRatio*(
    n: int, a, b: ScalableReg
  ): ScalableReg {.importc: "sf_ratio", header: "${path}/loopops.h".}
  func vlNegate*(
    n: int, a: ScalableReg
  ): ScalableReg {.importc: "sf_negate", header: "${path}/loopops.h".}

template vectorTarget*(name: untyped) {.untyped.} =
  when defined(arm64):
    specializeTarget(name, scalableLoopTarget)

when flagScalable or defined(nimonyPlugin):
  func hasMoreScalable*(dst: openArray[float32], offset: int): bool {.inline.} =
    system.`<`(offset, system.len(dst))

  func scalableStep*(dst: openArray[float32], offset: int): int {.inline.} =
    let remaining = system.`-`(system.len(dst), offset)
    let n = rawStep(remaining)
    if system.`<=`(n, 0) or system.`<`(remaining, n):
      failedAssertImpl("Simdfony: invalid hardware step")
    n

  func advanceScalable*(offset: var int, active: int) {.inline.} =
    offset = system.`+`(offset, active)

  func sfVlInputAddr(src: openArray[float32], offset, n: int): ptr float32 {.inline.} =
    if system.`<=`(n, 0) or system.`<`(offset, 0) or
        system.`<`(system.`-`(system.len(src), n), offset):
      failedAssertImpl("Simdfony: invalid-range")
    addr src[offset]

  func sfVlOutputAddr(
      dst: var openArray[float32], offset, n: int
  ): ptr float32 {.inline.} =
    if system.`<=`(n, 0) or system.`<`(offset, 0) or
        system.`<`(system.`-`(system.len(dst), n), offset):
      failedAssertImpl("Simdfony: invalid-range")
    addr dst[offset]

  template vlLoad*(active, src, offset: untyped): untyped {.untyped.} =
    sfVlRead(active, sfVlInputAddr(src, offset, active))

  template vlStore*(active, dst, offset, val: untyped) {.untyped.} =
    sfVlWrite(active, sfVlOutputAddr(dst, offset, active), val)
