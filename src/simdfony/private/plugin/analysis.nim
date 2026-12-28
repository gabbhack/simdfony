## Host-only MapSpec cost and form-validity policy analysis.
## Included by expandloops.nim after mapspec.nim.
##
## Separation of concerns (§3.0, §3.2–3.3, §8):
## - T6a (PIN e5cbbd77): preserves exact `pinNativeBudget = 5` and literal gate
##   over `MapSpec` so selected plans match the original `src/` plugin.
## - T6b readiness (NEXT amd64): cleanly isolates form-validity and cost analysis
##   (`NativeFormPolicy`, `formValidNextAmd64`) without affecting PIN or arm64.

type
  NativeFormPolicy* = enum
    nfpPinBudget ## PIN e5cbbd77: universal nativeBudget <= 5, rejects f32 literals
    nfpNextAmd64 ## T6b candidate for NEXT amd64: separate form-validity + cost rules

  MapFacts* = object
    pinCost*: int
    nodeCount*: int
    distinctReadSpans*: int
    hasLiterals*: bool
    hasDiv*: bool
    readsDst*: bool
    inputCount*: int

proc pinNativeCost*(spec: MapSpec, idx: int): int =
  ## Exhaustive cost walk over MapSpec matching original PIN loopplan.nativeCost.
  let node = spec.nodes[idx]
  case node.kind
  of mnRead:
    1
  of mnScalar:
    1
  of mnLiteralF32:
    pinNativeBudget + 1
  of mnNeg:
    1 + pinNativeCost(spec, node.lhs)
  of mnAdd, mnSub, mnMul, mnDiv:
    1 + pinNativeCost(spec, node.lhs) + pinNativeCost(spec, node.rhs)

proc collectMapStats(spec: MapSpec, idx: int, hasDiv: var bool, count: var int) =
  ## Exhaustive walk over MapSpec nodes for policy facts.
  inc count
  let node = spec.nodes[idx]
  case node.kind
  of mnRead, mnScalar, mnLiteralF32:
    discard
  of mnNeg:
    collectMapStats(spec, node.lhs, hasDiv, count)
  of mnAdd, mnSub, mnMul:
    collectMapStats(spec, node.lhs, hasDiv, count)
    collectMapStats(spec, node.rhs, hasDiv, count)
  of mnDiv:
    hasDiv = true
    collectMapStats(spec, node.lhs, hasDiv, count)
    collectMapStats(spec, node.rhs, hasDiv, count)

proc analyzeMap*(spec: MapSpec): MapFacts =
  var hasDiv = false
  var count = 0
  collectMapStats(spec, spec.root, hasDiv, count)
  MapFacts(
    pinCost: pinNativeCost(spec, spec.root),
    nodeCount: count,
    distinctReadSpans: spec.distinctReadSpans,
    hasLiterals: spec.hasLiterals,
    hasDiv: hasDiv,
    readsDst: spec.readsDst,
    inputCount: spec.inputCount,
  )

proc fitsNativePin*(facts: MapFacts): bool =
  ## T6a PIN rule: identical to original `nativeCost(rhs) <= nativeBudget`.
  facts.pinCost <= pinNativeBudget

proc formValidNextAmd64*(facts: MapFacts): bool =
  ## T6b readiness (§3.3): on unmodified NEXT amd64, 3+ distinct read slices
  ## hit Arkham's `aggrAddrInto` `cmp` bug. Keep form validity separate from cost
  ## and never apply amd64 rules to arm64.
  facts.distinctReadSpans < 3

proc fitsNativeForPolicy*(facts: MapFacts, pol: NativeFormPolicy): bool =
  case pol
  of nfpPinBudget:
    fitsNativePin(facts)
  of nfpNextAmd64:
    formValidNextAmd64(facts)
