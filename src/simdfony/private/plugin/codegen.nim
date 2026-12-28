## MapSpec-driven NIF code generator for simdLoop / simdLoopWith.
## Host-only (included by expandloops.nim).
##
## Guarantees:
## - Every consumer uses an exhaustive `case` over `MapNodeKind` (no `else:`).
## - Never re-parses raw NIF expressions or performs float64/string round-trips.
## - Public generated routine has the EXACT original signature on ALL builds
##   (including `-d:simdfonyScalable`, with NO hidden default Execution param).
## - Validates ALL slice parameters (lengths first, overlaps second) before
##   dispatch or first write, and returns early on empty spans with zero probes.
## - All private routines use `genSym()`, and all library ops use `bindSym`.

type KernelTarget = enum
  ktBaseline
  ktMid
  ktWide

proc freshIdent(spec: MapSpec, base: string): string =
  result = base
  while spec.hasParamStyleInsensitive(result) or
      spec.indexName.namedStyleInsensitive(result) or
      spec.name.namedStyleInsensitive(result) or
      (spec.hasWith and spec.withName.namedStyleInsensitive(result))
  :
    result.add "X"

proc buildForwardParams(
    spec: MapSpec, withExec: bool, execIdent: string, fwdNames: var seq[string]
): NifBuilder =
  ## Builds parameter list for public wrappers, renaming any `_` scalar params
  ## to unique non-colliding identifiers so they can be forwarded to kernels.
  var ignoredBase = "simdfonyIgnored"
  fwdNames = newSeq[string](spec.params.len)
  result = createTree()
  result.withTree ParamsU, spec.info:
    if withExec:
      result.withTree ParamU, spec.info:
        result.addIdent execIdent
        result.addEmptyNode2()
        result.bindSym "Execution"
        result.addEmptyNode()
    for i in 0 ..< spec.params.len:
      let p = spec.params[i]
      if p.isDiscard:
        let chosen = freshIdent(spec, ignoredBase)
        ignoredBase = chosen & "X"
        fwdNames[i] = chosen
        result.withTree ParamU, p.info:
          result.addIdent chosen
          result.addEmptyNode2()
          result.addSubtree p.typ
          result.addEmptyNode()
      else:
        fwdNames[i] = p.name.identText
        result.addSubtree p.node

# --- Exhaustive MapSpec expression emitters ---

proc emitIndexedExpr(t: var NifBuilder, spec: MapSpec, nodeIdx: int, idxIdent: string) =
  let node = spec.nodes[nodeIdx]
  case node.kind
  of mnRead:
    t.withTree CallX, node.info:
      t.bindSym "[]"
      t.addSubtree spec.params[node.paramId].name
      t.addIdent idxIdent
  of mnScalar:
    t.addSubtree spec.params[node.paramId].name
  of mnLiteralF32:
    t.addSubtree node.litToken
  of mnNeg:
    t.withTree CallX, node.info:
      t.bindSym "-"
      t.emitIndexedExpr spec, node.lhs, idxIdent
  of mnAdd:
    t.withTree CallX, node.info:
      t.bindSym "+"
      t.emitIndexedExpr spec, node.lhs, idxIdent
      t.emitIndexedExpr spec, node.rhs, idxIdent
  of mnSub:
    t.withTree CallX, node.info:
      t.bindSym "-"
      t.emitIndexedExpr spec, node.lhs, idxIdent
      t.emitIndexedExpr spec, node.rhs, idxIdent
  of mnMul:
    t.withTree CallX, node.info:
      t.bindSym "*"
      t.emitIndexedExpr spec, node.lhs, idxIdent
      t.emitIndexedExpr spec, node.rhs, idxIdent
  of mnDiv:
    t.withTree CallX, node.info:
      t.bindSym "/"
      t.emitIndexedExpr spec, node.lhs, idxIdent
      t.emitIndexedExpr spec, node.rhs, idxIdent

proc emitFixedExpr(
    t: var NifBuilder,
    spec: MapSpec,
    nodeIdx: int,
    packIdent, offIdent: string,
    padded: bool,
) =
  let node = spec.nodes[nodeIdx]
  case node.kind
  of mnRead:
    t.withTree CallX, node.info:
      if padded:
        t.bindSym "partBlockLoad"
      else:
        t.bindSym "fullBlockLoad"
      t.addIdent packIdent
      t.addSubtree spec.params[node.paramId].name
      t.addIdent offIdent
  of mnScalar:
    t.withTree CallX, node.info:
      t.bindSym "splat"
      t.addIdent packIdent
      t.addSubtree spec.params[node.paramId].name
  of mnLiteralF32:
    t.withTree CallX, node.info:
      t.bindSym "splat"
      t.addIdent packIdent
      t.addSubtree node.litToken
  of mnNeg:
    t.withTree CallX, node.info:
      t.bindSym "-"
      t.emitFixedExpr spec, node.lhs, packIdent, offIdent, padded
  of mnAdd:
    t.withTree CallX, node.info:
      t.bindSym "+"
      t.emitFixedExpr spec, node.lhs, packIdent, offIdent, padded
      t.emitFixedExpr spec, node.rhs, packIdent, offIdent, padded
  of mnSub:
    t.withTree CallX, node.info:
      t.bindSym "-"
      t.emitFixedExpr spec, node.lhs, packIdent, offIdent, padded
      t.emitFixedExpr spec, node.rhs, packIdent, offIdent, padded
  of mnMul:
    t.withTree CallX, node.info:
      t.bindSym "*"
      t.emitFixedExpr spec, node.lhs, packIdent, offIdent, padded
      t.emitFixedExpr spec, node.rhs, packIdent, offIdent, padded
  of mnDiv:
    t.withTree CallX, node.info:
      t.bindSym "/"
      t.emitFixedExpr spec, node.lhs, packIdent, offIdent, padded
      t.emitFixedExpr spec, node.rhs, packIdent, offIdent, padded

proc emitScalableExpr(
    t: var NifBuilder, spec: MapSpec, nodeIdx: int, activeIdent, offIdent: string
) =
  let node = spec.nodes[nodeIdx]
  case node.kind
  of mnRead:
    t.withTree CallX, node.info:
      t.bindSym "vlLoad"
      t.addIdent activeIdent
      t.addSubtree spec.params[node.paramId].name
      t.addIdent offIdent
  of mnScalar:
    t.withTree CallX, node.info:
      t.bindSym "vlFill"
      t.addIdent activeIdent
      t.addSubtree spec.params[node.paramId].name
  of mnLiteralF32:
    t.withTree CallX, node.info:
      t.bindSym "vlFill"
      t.addIdent activeIdent
      t.addSubtree node.litToken
  of mnNeg:
    t.withTree CallX, node.info:
      t.bindSym "vlNegate"
      t.addIdent activeIdent
      t.emitScalableExpr spec, node.lhs, activeIdent, offIdent
  of mnAdd:
    t.withTree CallX, node.info:
      t.bindSym "vlPlus"
      t.addIdent activeIdent
      t.emitScalableExpr spec, node.lhs, activeIdent, offIdent
      t.emitScalableExpr spec, node.rhs, activeIdent, offIdent
  of mnSub:
    t.withTree CallX, node.info:
      t.bindSym "vlMinus"
      t.addIdent activeIdent
      t.emitScalableExpr spec, node.lhs, activeIdent, offIdent
      t.emitScalableExpr spec, node.rhs, activeIdent, offIdent
  of mnMul:
    t.withTree CallX, node.info:
      t.bindSym "vlTimes"
      t.addIdent activeIdent
      t.emitScalableExpr spec, node.lhs, activeIdent, offIdent
      t.emitScalableExpr spec, node.rhs, activeIdent, offIdent
  of mnDiv:
    t.withTree CallX, node.info:
      t.bindSym "vlRatio"
      t.addIdent activeIdent
      t.emitScalableExpr spec, node.lhs, activeIdent, offIdent
      t.emitScalableExpr spec, node.rhs, activeIdent, offIdent

# --- Private kernel routine emitters ---

proc emitIndexedLoopStmt(
    t: var NifBuilder,
    spec: MapSpec,
    startIdent: string,
    fromZero: bool,
    idxIdent: string,
) =
  let info = spec.bodyInfo
  let dstName = spec.params[0].name
  t.withTree ForS, info:
    t.withTree CallX, info:
      t.bindSym "laneIndices"
      if fromZero:
        t.addIntLit 0
      else:
        t.addIdent startIdent
      t.withTree CallX, info:
        t.bindSym "len"
        t.addSubtree dstName
    t.withTree UnpackflatU, info:
      t.withTree LetS, info:
        t.addIdent idxIdent
        t.addEmptyNode4()
    t.withTree StmtsS, info:
      t.withTree CallS, info:
        t.bindSym "[]="
        t.addSubtree dstName
        t.addIdent idxIdent
        t.emitIndexedExpr spec, spec.root, idxIdent

proc emitIndexedKernel(t: var NifBuilder, spec: MapSpec, sym: SymId) =
  let info = spec.info
  let idxIdent = freshIdent(spec, "simdfonyIdx")
  t.withTree spec.routineKind, info:
    t.addSymDef sym, info
    t.addEmptyNode3()
    t.addSubtree spec.paramsCursor
    t.addEmptyNode()
    t.withTree PragmasU, info:
      t.addIdent "noinline"
    t.addEmptyNode()
    t.withTree StmtsS, spec.bodyInfo:
      t.emitIndexedLoopStmt spec, "", true, idxIdent

proc bindFitsConst(t: var NifBuilder, fitsPin, validNextAmd64: bool) =
  if fitsPin:
    if validNextAmd64:
      t.bindSym "fitsTT"
    else:
      t.bindSym "fitsTF"
  else:
    if validNextAmd64:
      t.bindSym "fitsFT"
    else:
      t.bindSym "fitsFF"

proc bindUseIndexedOnlyConst(t: var NifBuilder, fitsPin, validNextAmd64: bool) =
  if fitsPin:
    if validNextAmd64:
      t.bindSym "useIndexedOnlyTT"
    else:
      t.bindSym "useIndexedOnlyTF"
  else:
    if validNextAmd64:
      t.bindSym "useIndexedOnlyFT"
    else:
      t.bindSym "useIndexedOnlyFF"

proc bindUseNativePack1Const(t: var NifBuilder, fitsPin, validNextAmd64: bool) =
  if fitsPin:
    if validNextAmd64:
      t.bindSym "useNativePack1TT"
    else:
      t.bindSym "useNativePack1TF"
  else:
    if validNextAmd64:
      t.bindSym "useNativePack1FT"
    else:
      t.bindSym "useNativePack1FF"

proc emitFixedKernel(
    t: var NifBuilder,
    spec: MapSpec,
    sym: SymId,
    width: int,
    target: KernelTarget,
    validNextAmd64: bool,
) =
  let info = spec.info
  let binfo = spec.bodyInfo
  let dstName = spec.params[0].name
  let packIdent = freshIdent(spec, "simdfonyPack")
  let offIdent = freshIdent(spec, "simdfonyOff")
  let valIdent = freshIdent(spec, "simdfonyVal")
  let tailValIdent = freshIdent(spec, "simdfonyTailVal")
  let idxIdent = freshIdent(spec, "simdfonyIdx")

  case target
  of ktBaseline:
    discard
  of ktMid, ktWide:
    t.withTree CallS, info:
      t.bindSym "specializeTarget"
      t.addSymUse sym, info
      if target == ktMid:
        t.bindSym "midTarget"
      else:
        t.bindSym "wideTarget"

  t.withTree spec.routineKind, info:
    t.addSymDef sym, info
    t.addEmptyNode3()
    t.addSubtree spec.paramsCursor
    t.addEmptyNode()
    t.withTree PragmasU, info:
      t.addIdent "noinline"
    t.addEmptyNode()
    t.withTree StmtsS, binfo:
      # type simdfonyPack = Pack[width, float32]
      t.withTree TypeS, binfo:
        t.addIdent packIdent
        t.addEmptyNode3()
        t.withTree AtT, binfo:
          t.bindSym "Pack"
          t.addIntLit width
          t.bindSym "float32"
      # var simdfonyOff = 0
      t.withTree VarS, binfo:
        t.addIdent offIdent
        t.addEmptyNode3()
        t.addIntLit 0
      # while hasFullBlock(simdfonyPack, dst, simdfonyOff):
      #   let simdfonyVal = <fixedExpr>
      #   fullBlockStore(simdfonyPack, dst, simdfonyOff, simdfonyVal)
      #   advanceBlock(simdfonyPack, simdfonyOff)
      t.withTree WhileS, binfo:
        t.withTree CallX, binfo:
          t.bindSym "hasFullBlock"
          t.addIdent packIdent
          t.addSubtree dstName
          t.addIdent offIdent
        t.withTree StmtsS, binfo:
          t.withTree LetS, binfo:
            t.addIdent valIdent
            t.addEmptyNode3()
            t.emitFixedExpr spec, spec.root, packIdent, offIdent, false
          t.withTree CallS, binfo:
            t.bindSym "fullBlockStore"
            t.addIdent packIdent
            t.addSubtree dstName
            t.addIdent offIdent
            t.addIdent valIdent
          t.withTree CallS, binfo:
            t.bindSym "advanceBlock"
            t.addIdent packIdent
            t.addIdent offIdent
      # Tail handling (W=1 covers every element in the full-block loop above).
      if width > 1:
        t.withTree WhenS, binfo:
          t.withTree ElifU, binfo:
            if validNextAmd64:
              t.bindSym "usePaddedTailNormal"
            else:
              t.bindSym "usePaddedTailNextGuard"
            t.withTree StmtsS, binfo:
              t.withTree IfS, binfo:
                t.withTree ElifU, binfo:
                  t.withTree CallX, binfo:
                    t.bindSym "hasTail"
                    t.addIdent packIdent
                    t.addSubtree dstName
                    t.addIdent offIdent
                  t.withTree StmtsS, binfo:
                    t.withTree LetS, binfo:
                      t.addIdent tailValIdent
                      t.addEmptyNode3()
                      t.emitFixedExpr spec, spec.root, packIdent, offIdent, true
                    t.withTree CallS, binfo:
                      t.bindSym "partBlockStore"
                      t.addIdent packIdent
                      t.addSubtree dstName
                      t.addIdent offIdent
                      t.addIdent tailValIdent
          t.withTree ElseU, binfo:
            t.withTree StmtsS, binfo:
              t.emitIndexedLoopStmt spec, offIdent, false, idxIdent

proc emitScalableKernel(t: var NifBuilder, spec: MapSpec, sym: SymId) =
  let info = spec.info
  let binfo = spec.bodyInfo
  let dstName = spec.params[0].name
  let offIdent = freshIdent(spec, "simdfonyOff")
  let activeIdent = freshIdent(spec, "simdfonyActive")
  let valIdent = freshIdent(spec, "simdfonyVal")

  t.withTree CallS, info:
    t.bindSym "vectorTarget"
    t.addSymUse sym, info
  t.withTree spec.routineKind, info:
    t.addSymDef sym, info
    t.addEmptyNode3()
    t.addSubtree spec.paramsCursor
    t.addEmptyNode()
    t.withTree PragmasU, info:
      t.addIdent "noinline"
    t.addEmptyNode()
    t.withTree StmtsS, binfo:
      t.withTree VarS, binfo:
        t.addIdent offIdent
        t.addEmptyNode3()
        t.addIntLit 0
      t.withTree WhileS, binfo:
        t.withTree CallX, binfo:
          t.bindSym "hasMoreScalable"
          t.addSubtree dstName
          t.addIdent offIdent
        t.withTree StmtsS, binfo:
          t.withTree LetS, binfo:
            t.addIdent activeIdent
            t.addEmptyNode3()
            t.withTree CallX, binfo:
              t.bindSym "scalableStep"
              t.addSubtree dstName
              t.addIdent offIdent
          t.withTree LetS, binfo:
            t.addIdent valIdent
            t.addEmptyNode3()
            t.emitScalableExpr spec, spec.root, activeIdent, offIdent
          t.withTree CallS, binfo:
            t.bindSym "vlStore"
            t.addIdent activeIdent
            t.addSubtree dstName
            t.addIdent offIdent
            t.addIdent valIdent
          t.withTree CallS, binfo:
            t.bindSym "advanceScalable"
            t.addIdent offIdent
            t.addIdent activeIdent

# --- Public wrapper emitters ---

type KernelSyms = object
  one, base, mid, wide, scalable: SymId

proc emitValidationAndEmptyReturn(
    t: var NifBuilder, spec: MapSpec, fwdNames: seq[string]
) =
  ## Enforces §5.1 validation order strictly BEFORE dispatch or first write:
  ## 1. All prInput lengths checked in parameter order (`length-mismatch`).
  ## 2. All prInput overlaps with dst checked in parameter order (`span-overlap`).
  ## 3. Early return on empty dst with zero CPU probes.
  let info = spec.info
  let dstName = fwdNames[0]
  for i in 1 ..< spec.params.len:
    if spec.params[i].role == prInput:
      t.withTree CallS, info:
        t.bindSym "requireSameSpanLen"
        t.addIdent dstName
        t.addIdent fwdNames[i]
  for i in 1 ..< spec.params.len:
    if spec.params[i].role == prInput:
      t.withTree CallS, info:
        t.bindSym "requireSpanNoOverlap"
        t.addIdent dstName
        t.addIdent fwdNames[i]
  t.withTree IfS, info:
    t.withTree ElifU, info:
      t.withTree CallX, info:
        t.bindSym "isEmptySpan"
        t.addIdent dstName
      t.withTree StmtsS, info:
        t.withTree RetS, info:
          t.addEmptyNode()

proc emitKernelCall(
    t: var NifBuilder, spec: MapSpec, sym: SymId, fwdNames: seq[string]
) =
  t.withTree CallS, spec.info:
    t.addSymUse sym, spec.info
    for name in fwdNames:
      t.addIdent name

proc emitDispatchBody(
    t: var NifBuilder,
    spec: MapSpec,
    syms: KernelSyms,
    fwdNames: seq[string],
    fitsPin, validNextAmd64: bool,
    singleBody: bool,
    useExecIdent: bool,
    execIdent: string,
) =
  let info = spec.info
  t.emitValidationAndEmptyReturn spec, fwdNames
  if singleBody:
    t.emitKernelCall spec, syms.one, fwdNames
  else:
    t.withTree CallS, info:
      t.bindSym "dispatchMap"
      if useExecIdent:
        t.addIdent execIdent
      else:
        t.bindSym "autoSelect"
      t.addIdent fwdNames[0]
      t.bindFitsConst fitsPin, validNextAmd64
      t.emitKernelCall spec, syms.one, fwdNames
      t.emitKernelCall spec, syms.base, fwdNames
      t.emitKernelCall spec, syms.mid, fwdNames
      t.emitKernelCall spec, syms.wide, fwdNames
      t.emitKernelCall spec, syms.scalable, fwdNames

proc emitPublicEntries(
    t: var NifBuilder,
    spec: MapSpec,
    syms: KernelSyms,
    fitsPin, validNextAmd64: bool,
    singleBody: bool,
) =
  let info = spec.info
  if spec.hasWith:
    # 1. Explicit-policy entry: func blendWith*(exec: Execution; ...)
    const execIdent = "exec"
    var withFwd: seq[string] = @[]
    var withParams = buildForwardParams(spec, true, execIdent, withFwd)
    t.withTree spec.routineKind, info:
      t.addSubtree spec.withName
      t.addSubtree spec.exported
      t.addEmptyNode2()
      t.addSubtree withParams.snapshot()
      t.addEmptyNode()
      t.addEmptyNode2()
      t.withTree StmtsS, info:
        t.emitDispatchBody spec,
          syms, withFwd, fitsPin, validNextAmd64, singleBody, true, execIdent

    # 2. Exact original signature entry: func blend*(...) -> blendWith(autoSelect, ...)
    var plainFwd: seq[string] = @[]
    var plainParams = buildForwardParams(spec, false, "", plainFwd)
    t.withTree spec.routineKind, info:
      t.addSubtree spec.name
      t.addSubtree spec.exported
      t.addEmptyNode2()
      t.addSubtree plainParams.snapshot()
      t.addEmptyNode()
      t.addEmptyNode2()
      t.withTree StmtsS, info:
        t.withTree CallS, info:
          t.addSubtree spec.withName
          t.bindSym "autoSelect"
          for name in plainFwd:
            t.addIdent name
  else:
    # Exact original signature ONLY: func blend*(...)
    var plainFwd: seq[string] = @[]
    var plainParams = buildForwardParams(spec, false, "", plainFwd)
    t.withTree spec.routineKind, info:
      t.addSubtree spec.name
      t.addSubtree spec.exported
      t.addEmptyNode2()
      t.addSubtree plainParams.snapshot()
      t.addEmptyNode()
      t.addEmptyNode2()
      t.withTree StmtsS, info:
        t.emitDispatchBody spec,
          syms, plainFwd, fitsPin, validNextAmd64, singleBody, false, ""

proc emitOneKernelChoice(
    t: var NifBuilder, spec: MapSpec, sym: SymId, fitsPin, validNextAmd64: bool
) =
  let info = spec.info
  t.withTree WhenS, info:
    t.withTree ElifU, info:
      t.bindUseNativePack1Const fitsPin, validNextAmd64
      t.withTree StmtsS, info:
        t.emitFixedKernel spec, sym, 1, ktBaseline, validNextAmd64
    t.withTree ElseU, info:
      t.withTree StmtsS, info:
        t.emitIndexedKernel spec, sym

proc emitStyleChecks(t: var NifBuilder, spec: MapSpec) =
  ## Enforces client-module ignoreStyle rules at sem time without relying on
  ## host flags or any spoofable global name: declares a freshly genSym'd local
  ## object tag type inside a local block and probes whether
  ## `simdfony_style_probe` has that exact private tag type via `compiles(...)`.
  ## No user-defined global const/var/proc/type can ever possess `<tagSym>`.
  if spec.styleChecks.len == 0:
    return
  let info = spec.info
  let tagSym = genSym()
  t.withTree BlockS, info:
    t.addEmptyNode()
    t.withTree StmtsS, info:
      t.withTree TypeS, info:
        t.addSymDef tagSym, info
        t.addEmptyNode3()
        t.withTree ObjectT, info:
          t.addEmptyNode()
      t.withTree ConstS, info:
        t.addIdent "simdfonyStyleProbe"
        t.addEmptyNode3()
        t.withTree CallX, info:
          t.bindSym "default"
          t.addSymUse tagSym, info
      for sc in spec.styleChecks:
        let vSym = genSym()
        t.withTree WhenS, sc.info:
          case sc.kind
          of scForbidIgnoreStyle:
            t.withTree ElifU, sc.info:
              t.withTree CallX, sc.info:
                t.bindSym "compiles"
                t.withTree BlockS, sc.info:
                  t.addEmptyNode()
                  t.withTree StmtsS, sc.info:
                    t.withTree LetS, sc.info:
                      t.addSymDef vSym, sc.info
                      t.addEmptyNode2()
                      t.addSymUse tagSym, sc.info
                      t.addIdent "simdfony_style_probe"
              t.withTree StmtsS, sc.info:
                t.withTree CallS, sc.info:
                  t.bindSym "failStyleCheck"
                  t.addStrLit "simdLoop: " & sc.msg
          of scRequireIgnoreStyle:
            t.withTree ElifU, sc.info:
              t.withTree CallX, sc.info:
                t.bindSym "compiles"
                t.withTree BlockS, sc.info:
                  t.addEmptyNode()
                  t.withTree StmtsS, sc.info:
                    t.withTree LetS, sc.info:
                      t.addSymDef vSym, sc.info
                      t.addEmptyNode2()
                      t.addSymUse tagSym, sc.info
                      t.addIdent "simdfony_style_probe"
              t.withTree StmtsS, sc.info:
                discard
            t.withTree ElseU, sc.info:
              t.withTree StmtsS, sc.info:
                t.withTree CallS, sc.info:
                  t.bindSym "failStyleCheck"
                  t.addStrLit "simdLoop: " & sc.msg

proc emitLoopModule*(spec: MapSpec, fitsPin, validNextAmd64: bool): NifBuilder =
  let info = spec.info
  let syms = KernelSyms(
    one: genSym(), base: genSym(), mid: genSym(), wide: genSym(), scalable: genSym()
  )
  var f32Name = createTree()
  f32Name.addIdent "float32"

  result = createTree()
  result.withTree StmtsS, info:
    # 0. Enforce client-module ignoreStyle rules before emitting declarations
    result.emitStyleChecks spec
    # 1. Check client-side native policy compatibility for -d:simdfonyLoopArray
    if not (fitsPin and validNextAmd64):
      result.withTree CallS, info:
        if fitsPin:
          result.bindSym "checkLoopPlanTF"
        elif validNextAmd64:
          result.bindSym "checkLoopPlanFT"
        else:
          result.bindSym "checkLoopPlanFF"
    # 2. Verify client did not shadow float32 or openArray[float32]
    result.withTree CallS, info:
      result.bindSym "requireFloat32"
      result.addSubtree f32Name.snapshot()
      result.addSubtree spec.params[0].typ.firstChild
    # 3. Target-side `when` decides which bodies to compile (§8.2 item 4)
    # Only module-scope plugin expansions get Nimony's forward declaration
    # pass, including inside a module-level `when`. Probe a fresh type declared
    # below so a local expansion never reaches the forward kernel references.
    let scopeMarker = genSym()
    result.withTree WhenS, info:
      result.withTree ElifU, info:
        result.withTree CallX, info:
          result.bindSym "not"
          result.withTree CallX, info:
            result.bindSym "compiles"
            result.addSymUse scopeMarker, info
        result.withTree StmtsS, info:
          var err =
            errorTree("simdLoop: routine must be declared at module scope", spec.name)
          result.addSubtree err.snapshot()
      # Single indexed body when indexed is the sole valid/useful path on this target.
      result.withTree ElifU, info:
        result.bindUseIndexedOnlyConst fitsPin, validNextAmd64
        result.withTree StmtsS, info:
          result.emitIndexedKernel spec, syms.one
          result.emitPublicEntries spec, syms, fitsPin, validNextAmd64, true
      # Single scalar body when dispatch cannot select a wider kernel.
      result.withTree ElifU, info:
        result.bindSym "useSingleLaneOnly"
        result.withTree StmtsS, info:
          result.emitOneKernelChoice spec, syms.one, fitsPin, validNextAmd64
          result.emitPublicEntries spec, syms, fitsPin, validNextAmd64, true
      # Multi-path fixed (+ optional wide x86 / scalable) bodies.
      result.withTree ElseU, info:
        result.withTree StmtsS, info:
          result.emitOneKernelChoice spec, syms.one, fitsPin, validNextAmd64
          result.emitFixedKernel spec, syms.base, 4, ktBaseline, validNextAmd64
          result.withTree WhenS, info:
            result.withTree ElifU, info:
              result.bindSym "wideLoops"
              result.withTree StmtsS, info:
                result.emitFixedKernel spec, syms.mid, 8, ktMid, validNextAmd64
                result.emitFixedKernel spec, syms.wide, 16, ktWide, validNextAmd64
          result.withTree WhenS, info:
            result.withTree ElifU, info:
              result.bindSym "scalableLoops"
              result.withTree StmtsS, info:
                result.emitScalableKernel spec, syms.scalable
          result.emitPublicEntries spec, syms, fitsPin, validNextAmd64, false
    result.withTree TypeS, info:
      result.addSymDef scopeMarker, info
      result.addEmptyNode3()
      result.bindSym "float32"
