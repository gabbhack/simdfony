## The plugin validates the expression on the host. Selection must happen
## in the client, not the host process (particularly for cross builds).
import accelerate
import trusted/[capabilities, selection]

type VectorizationPlan* = enum
  automatic, scalarLoop, arrayLoop, fixedLoop, scalableLoop

const
  # Arkham on the pinned compiler cannot spill SIMD values. Do not lift
  # expressions larger than a load, two broadcasts, a product and an add.
  nativeBudget = 5
  shortLoop = 32 # two complete 512-bit float32 blocks

when defined(simdfonyLoopScalar):
  const requestedPlan* = scalarLoop
elif defined(simdfonyLoopArray):
  const requestedPlan* = arrayLoop
elif defined(simdfonyLoopFixed):
  const requestedPlan* = fixedLoop
elif defined(simdfonyLoopScalable):
  const requestedPlan* = scalableLoop
else:
  const requestedPlan* = automatic

# Orthogonal to width selection. Only a fixed pack body has an explicit
# tail; the array compiler and the scalable active count own theirs.
const scalarTail* = defined(simdfonyScalarTail)

when not defined(nimonyPlugin):
  when defined(simdfonyScalarTail) and defined(simdfonyPaddedTail):
    {.error: "simdLoop: select at most one tail".}
  when int(defined(simdfonyLoopScalar)) + int(defined(simdfonyLoopArray)) +
       int(defined(simdfonyLoopFixed)) + int(defined(simdfonyLoopScalable)) > 1:
    {.error: "simdLoop: select at most one plan".}
  when defined(simdfonyLoopScalable) and not scalableKernels:
    {.error: "simdLoop: scalable plan needs simdfonyScalable".}

when defined(nimonyPlugin):
  import plugins

  proc nativeCost(n: NifCursor): int =
    # Count loads, broadcasts and arithmetic temporaries conservatively: the
    # pinned Arkham cannot spill a vector, and literal broadcasts may use the
    # low bits of a double (e.g. 3.25'f32 becomes 0). Keep affine loops (5).
    case n.exprKind
    of AtX: 1
    of ParX: nativeCost(n.firstChild)
    of PrefixX, InfixX:
      var operand = n.firstChild
      skip operand
      var total = 1
      while operand.hasMore:
        inc total, nativeCost(operand)
        skip operand
      total
    of SufX: nativeBudget + 1
    else: 1

  proc fitsNative*(rhs: NifCursor): bool =
    # Compare outside the client: both `<` and even `system` can be shadowed.
    nativeCost(rhs) <= nativeBudget

# Only the budget test is host-independent. Apply it on native targets.
template chooseBody*(fits, arrayBody, packBody: untyped) {.untyped.} =
  when defined(nimNativeBackend) and not fits:
    when requestedPlan == arrayLoop:
      {.error: "simdLoop: expression outside native array budget".}
    else: packBody
  elif requestedPlan == arrayLoop or (requestedPlan == automatic and defined(nimNativeBackend)):
    arrayBody
  else: packBody

# The scalar lowering is Pack[1] without a CPU query or wide x86 entries.
const wideLoops* = multiX86 and requestedPlan != scalarLoop

func preferBase(values: openArray[float32]; level: SimdLevel): bool {.inline.} =
  level == avx512 and values.len < shortLoop

template chooseLoop*(span, level, one, base, mid, wide: untyped) {.untyped.} =
  when requestedPlan == scalarLoop: one
  elif requestedPlan == automatic and multiX86:
    if preferBase(span, level): base
    else: choose(level, one, base, mid, wide)
  else: choose(level, one, base, mid, wide)

template chooseVL*(variable, fixed: untyped) {.untyped.} =
  when scalableKernels and (requestedPlan == automatic or requestedPlan == scalableLoop):
    if scalableAvailable(): variable
    else: fixed
  else: fixed
