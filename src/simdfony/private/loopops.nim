## Only locals and intrinsics use a sizeless C type; never place it in a
## Pack, return it from a kernel, pass through the ABI or take its size.
import accelerate, selection
when scalableKernels: import scalable

when scalableKernels or defined(nimonyPlugin):
  when defined(arm64):
    var loopTarget {.importc: "SF_LOOP_TARGET", header: "${path}/loopops.h".}: cstring
  type Register {.importc: "sf_lanes_f32", header: "${path}/loopops.h", bycopy.} = object
  func step(left: int): int {.importc: "sf_step", header: "${path}/loopops.h".}
  func read(n: int; src: ptr float32): Register {.importc: "sf_read", header: "${path}/loopops.h".}
  func write(n: int; dst: ptr float32; v: Register) {.importc: "sf_write", header: "${path}/loopops.h".}
  func vlFill*(n: int; x: float32): Register {.importc: "sf_fill", header: "${path}/loopops.h".}
  func vlPlus*(n: int; a, b: Register): Register {.importc: "sf_plus", header: "${path}/loopops.h".}
  func vlMinus*(n: int; a, b: Register): Register {.importc: "sf_minus", header: "${path}/loopops.h".}
  func vlTimes*(n: int; a, b: Register): Register {.importc: "sf_times", header: "${path}/loopops.h".}
  func vlRatio*(n: int; a, b: Register): Register {.importc: "sf_ratio", header: "${path}/loopops.h".}
  func vlNegate*(n: int; a: Register): Register {.importc: "sf_negate", header: "${path}/loopops.h".}

template vectorTarget*(name: untyped) {.untyped.} =
  when defined(arm64): specialize(name, loopTarget)

template mapVL*(values: var openArray[float32]; count, item, expression: untyped) {.untyped.} =
  var i = 0
  let size = system.len(values)
  while i < size:
    let count = step(size - i)
    let item = read(count, addr values[i])
    write(count, addr values[i], expression)
    i += count

template chooseVL*(variable, fixed: untyped) {.untyped.} =
  when scalableKernels:
    if hasVectors() != 0: variable
    else: fixed
  else: fixed

template requireFloat32*(lane: typedesc) {.untyped.} =
  when not (lane is system.float32):
    {.error: "simdLoop: expected built-in float32".}

# On native the optimizer recognizes simple array loops, but cannot undo
# explicit Pack construction and copying to recover that loop afterwards.
const nativeLoop* = defined(nimNativeBackend)

# Below two full 512-bit blocks the baseline path has a much cheaper tail.
# Only simdLoop calls with the default ceiling have this freedom: callers of
# simdKernel may observe the selected number of lanes.
template chooseLoop*(span, level, one, base, mid, wide: untyped): untyped {.untyped.} =
  when multiX86:
    if level == avx512 and system.len(span) < 32: base
    else: choose(level, one, base, mid, wide)
  else:
    choose(level, one, base, mid, wide)
