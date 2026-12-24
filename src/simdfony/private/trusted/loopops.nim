## Only locals and intrinsics use a sizeless C type; never place it in a
## Pack, return it from a kernel, pass through the ABI or take its size.
import simdfony/private/accelerate
import selection, std/assertions
import simdfony/private/trusted/capabilities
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

when scalableKernels or defined(nimonyPlugin):
  # Bind pointer calculation and progress before expanding the user expression.
  iterator segments(values: var openArray[float32]): tuple[start: ptr float32, active, offset: int] =
    var i = 0
    while i < values.len:
      let n = step(values.len - i)
      if n <= 0 or n > values.len - i: failedAssertImpl("Simdfony: invalid hardware step")
      yield (start: addr values[i], active: n, offset: i)
      inc i, n

template mapVL*(values: var openArray[float32]; count, item, expression: untyped) {.untyped.} =
  for segment in segments(values):
    let count = segment.active
    let item = read(count, segment.start)
    write(count, segment.start, expression)

when scalableKernels or defined(nimonyPlugin):
  func inputAddress(src: openArray[float32]; i, n: int): ptr float32 {.inline.} =
    if n <= 0 or i < 0 or i > src.len - n: failedAssertImpl("simdLoop: short vector input")
    addr src[i]

  template vlInput*(count, src, index: untyped): untyped {.untyped.} =
    read(count, inputAddress(src, index, count))

template mapVLInputs*(values: var openArray[float32]; count, index, expression: untyped) {.untyped.} =
  for segment in segments(values):
    let count = segment.active
    let index = segment.offset
    write(count, segment.start, expression)

template chooseVL*(variable, fixed: untyped) {.untyped.} =
  when scalableKernels:
    if scalableAvailable(): variable
    else: fixed
  else: fixed

template requireFloat32*(lane, span: typedesc) {.untyped.} =
  when not (lane is system.float32):
    {.error: "simdLoop: expected built-in float32".}
  elif not (span is system.openArray[system.float32]):
    {.error: "simdLoop: expected built-in openArray[float32]".}

# On native the optimizer recognizes simple array loops, but cannot undo
# explicit Pack construction and copying to recover that loop afterwards.
const nativeLoop* = defined(nimNativeBackend)

# Below two full 512-bit blocks the baseline path has a much cheaper tail.
# Only simdLoop calls with the default ceiling have this freedom: callers of
# simdKernel may observe the selected number of lanes.
func preferBase(values: openArray[float32]; level: SimdLevel): bool {.inline.} =
  level == avx512 and values.len < 32

template chooseLoop*(span, level, one, base, mid, wide: untyped): untyped {.untyped.} =
  when multiX86:
    if preferBase(span, level): base
    else: choose(level, one, base, mid, wide)
  else:
    choose(level, one, base, mid, wide)

func checkLoopInput*(dst, src: openArray[float32]) {.inline.} =
  # The wrapper checks every input before dispatching. Only the destination
  # can introduce cross-iteration dependencies; sources may alias one another.
  if dst.len != src.len: failedAssertImpl("simdLoop: unequal span lengths")
  if dst.len == 0: return
  let a = cast[uint](addr dst[0])
  let b = cast[uint](addr src[0])
  if a == b: return
  let distance = if a < b: b - a else: a - b
  # No end-address addition or unchecked length multiplication.
  if distance div uint(sizeof(float32)) < uint(dst.len):
    failedAssertImpl("simdLoop: partially overlapping input")
