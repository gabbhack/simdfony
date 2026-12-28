## Compile-time plan/tail flags and target-side body selection predicates for simdLoop.
## Imported by both the client runtime and the compiler plugin (never imports `plugins`).
import simdfony/private/facts

type LoopPlanOverride* = enum
  lpAuto ## Automatic plan selection via plan.chooseMap
  lpScalar ## -d:simdfonyLoopScalar: single scalar/indexed body, no CPU probe
  lpArray ## -d:simdfonyLoopArray: single indexed body (checked against native policy)
  lpFixed ## -d:simdfonyLoopFixed: fixed-width Pack[4/8/16] blocks
  lpScalable
    ## -d:simdfonyLoopScalable: scalable SVE/RVV loop (requires -d:simdfonyScalable)

const
  pinNativeBudget* = 5

  requestedPlan*: LoopPlanOverride =
    when flagLoopScalar:
      lpScalar
    elif flagLoopArray:
      lpArray
    elif flagLoopFixed:
      lpFixed
    elif flagLoopScalable:
      lpScalable
    else:
      lpAuto

  ## V2 default (§8.2): scalar tail for fixed blocks; padded tail is an opt-in control.
  usePaddedTail* = flagPaddedTail
  useScalarTail* = not usePaddedTail

  isNativeBackend* = flagNativeBackend
  isScalarPlan* = requestedPlan == lpScalar
  isArrayPlan* = requestedPlan == lpArray
  isFixedPlan* = requestedPlan == lpFixed
  isScalablePlan* = requestedPlan == lpScalable

  ## Opt-in T6b native amd64 form-validity policy (§3.0, §3.2–3.3, §8).
  ## Strictly gated behind BOTH `-d:simdfonyNextAmd64Policy` AND a verified NEXT
  ## profile (`-d:simdfonyVerifiedNextProfile`, never under `-d:simdfonyProfilePin`).
  ## Strictly scoped to amd64 native backend: never changes PIN default builds,
  ## never applies to C backend, and never applies to arm64.
  verifiedNextAmd64 =
    defined(simdfonyVerifiedNextProfile) and (not defined(simdfonyProfilePin)) and
    (currentArch == archAmd64) and (currentBackend == backendNative)
  useNextAmd64Policy* = verifiedNextAmd64 and defined(simdfonyNextAmd64Policy)

when not defined(nimonyPlugin):
  when defined(simdfonyProfilePin) and
      (defined(simdfonyNextAmd64Policy) or defined(simdfonyVerifiedNextProfile)):
    {.
      error:
        "simdLoop: simdfonyNextAmd64Policy / simdfonyVerifiedNextProfile cannot be enabled under the PIN compiler profile"
    .}
  elif defined(simdfonyNextAmd64Policy) and not defined(simdfonyVerifiedNextProfile):
    {.
      error:
        "simdLoop: simdfonyNextAmd64Policy requires a verified NEXT compiler profile (-d:simdfonyVerifiedNextProfile)"
    .}

const

  ## Target-side resolution of (fitsPin, validNextAmd64) pairs {TT, FF, FT, TF}:
  fitsTT* = true
  fitsFF* = false
  fitsFT* = useNextAmd64Policy
  fitsTF* = not useNextAmd64Policy

  ## Single indexed body serves every execution mode when true (no duplicate 1/4/8/16 copies).
  useIndexedOnlyTT* =
    isArrayPlan or (flagNativeBackend and (requestedPlan == lpAuto)) or flagScalar
  useIndexedOnlyFF* =
    (isArrayPlan and (not flagNativeBackend)) or (
      flagScalar and (not flagNativeBackend)
    )
  useIndexedOnlyFT* = when useNextAmd64Policy: useIndexedOnlyTT else: useIndexedOnlyFF
  useIndexedOnlyTF* = when useNextAmd64Policy: useIndexedOnlyFF else: useIndexedOnlyTT

  useNativePack1TT* = flagNativeBackend and (isScalarPlan or isFixedPlan)
  useNativePack1FF* = flagNativeBackend
  useNativePack1FT* =
    flagNativeBackend and (isScalarPlan or isFixedPlan or (not useNextAmd64Policy))
  useNativePack1TF* =
    flagNativeBackend and (isScalarPlan or isFixedPlan or useNextAmd64Policy)

  ## Only verified NEXT amd64 needs the §3.3 workaround for 3+ read slices.
  ## T6b always protects them. For the forced fixed plan without T6b,
  ## honor an explicit scalar tail for control runs.
  usePaddedTailNormal* = usePaddedTail
  usePaddedTailNextGuard* =
    usePaddedTail or useNextAmd64Policy or
    (verifiedNextAmd64 and isFixedPlan and (not flagScalarTail))

  wideLoops* =
    hasMultiX86 and (requestedPlan != lpScalar) and (requestedPlan != lpArray)
  scalableLoops* =
    flagScalable and (requestedPlan == lpAuto or requestedPlan == lpScalable)
  # Match chooseMap: portable C has only the indexed path unless RVV is enabled.
  useSingleLaneOnly* =
    isScalarPlan or flagScalar or
    not (
      hasMultiX86 or hasCNeon or scalableLoops or
      (flagNativeBackend and currentArch == archAmd64)
    )

template checkLoopPlanFF*() {.untyped.} =
  when flagNativeBackend and isArrayPlan:
    when useNextAmd64Policy:
      {.error: "simdLoop: expression form not supported by native array policy".}
    else:
      {.error: "simdLoop: expression outside native array budget".}

template checkLoopPlanFT*() {.untyped.} =
  when flagNativeBackend and (not useNextAmd64Policy) and isArrayPlan:
    {.error: "simdLoop: expression outside native array budget".}

template checkLoopPlanTF*() {.untyped.} =
  when flagNativeBackend and useNextAmd64Policy and isArrayPlan:
    {.error: "simdLoop: expression form not supported by native array policy".}
