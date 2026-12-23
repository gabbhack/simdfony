## Only locals and intrinsics use a sizeless C type; never place it in a
## Pack, return it from a kernel, pass through the ABI or take its size.
import accelerate, selection
when scalableKernels: import scalable

when scalableKernels or defined(nimonyPlugin):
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
  when defined(arm64): specialize(name, "SF_LOOP_TARGET")

template mapVL*(values: var openArray[float32]; count, item, expression: untyped) {.untyped.} =
  var i = 0
  while i < values.len:
    let count = step(values.len - i)
    let item = read(count, addr values[i])
    write(count, addr values[i], expression)
    i += count

template chooseVL*(variable, fixed: untyped) {.untyped.} =
  when scalableKernels:
    if hasVectors() != 0: variable
    else: fixed
  else: fixed
