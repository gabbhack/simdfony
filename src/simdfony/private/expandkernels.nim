## Template plugin, run by nimony on the build host. Leave all target
## decisions and type checking to the consuming module, including when
## cross-compiling. Never parse or interpolate user code as source text.
import plugins
import ".." / vectors
import selection
import accelerate, loopops
include loopgen

proc laneSize(lane: NifCursor): int =
  if lane.kind != Ident: return 0
  case lane.identText
  of "byte", "uint8", "int8": 1
  of "uint16", "int16": 2
  of "uint32", "int32", "float32": 4
  of "uint64", "int64", "float64": 8
  else: 0

proc emitBody(t: var NifBuilder; r: Routine; lane, pack: NifCursor; width: int) =
  t.withTree StmtsS, r.body.info:
    t.withTree TypeS, pack.info:
      t.addSubtree pack
      t.addEmptyNode3()
      t.withTree AtT, lane.info:
        t.bindSym "Pack"
        t.addIntLit width
        t.addSubtree lane
    for s in r.body.children: t.addSubtree s

proc emitKernel(t: var NifBuilder; kind: NimonyStmt; r: Routine;
                sym: SymId; lane, pack: NifCursor; width: int; target = "") =
  if target.len != 0:
    t.withTree CallS, r.name.info:
      t.bindSym "specialize"
      t.addSymUse sym, r.name.info
      if target == "SF_MID": t.bindSym "midTarget"
      else: t.bindSym "wideTarget"
  t.withTree kind, r.name.info:
    t.addSymDef sym, r.name.info
    t.addEmptyNode3()
    t.addSubtree r.params
    t.addSubtree r.retType
    t.withTree PragmasU, r.name.info: t.addIdent "noinline"
    t.addEmptyNode()
    t.emitBody r, lane, pack, width

proc emitCall(t: var NifBuilder; r: Routine; sym: SymId) =
  t.withTree CallX, r.name.info:
    t.addSymUse sym, r.name.info
    for p in r.params.children: t.addSubtree asLocal(p).name

proc expand(n: NifCursor): NifBuilder =
  var arg = callArgs(n)
  let autoLoop = n.arity(2)
  if not autoLoop and not n.arity(4): return errorTree("expected a kernel block", n)
  var lane = arg
  var pack = arg
  var laneName = createTree()
  var packName = createTree()
  if not autoLoop:
    skip arg
    pack = arg
    if pack.kind != Ident: return errorTree("expected an identifier for the pack", pack)
    skip arg
  else:
    laneName.addIdent "float32"
    lane = laneName.snapshot()
  let size = laneSize(lane)
  if size == 0: return errorTree("simdKernel needs a built-in SIMD lane type", lane)
  if arg.stmtKind != StmtsS: return errorTree("simdKernel expects a routine block", arg)
  var c = arg.firstChild
  if not c.hasMore or c.stmtKind notin {FuncS, ProcS}:
    return errorTree("expected one func or proc", arg)
  let kind = c.stmtKind
  var r = asRoutine(c)
  skip c
  if c.hasMore: return errorTree("expected one func or proc", c)
  # Nimony lowers {.simdLoop.} to the same template call as simdLoop:,
  # leaving (pragmas) instead of a dot after consuming the annotation.
  let emptyPragmas = r.pragmas.kind == DotToken or
    (r.pragmas.otherKind == PragmasU and r.pragmas.arity(0))
  if not emptyPragmas and autoLoop:
    return errorTree("simdLoop: additional routine pragmas are not supported", r.pragmas)
  if r.name.kind != Ident or r.typevars.kind != DotToken or not emptyPragmas or
      r.body.stmtKind != StmtsS or r.params.otherKind != ParamsU:
    return errorTree("expected a named non-generic kernel with a body and no pragmas", r.name)
  for p in r.params.children:
    let param = asLocal(p)
    if param.name.kind != Ident or param.val.kind != DotToken or param.pragmas.kind != DotToken:
      return errorTree("expected plain parameters without defaults", p)
    if param.name.identText == "simdfonyMax" or (not autoLoop and param.name.identText == pack.identText):
      return errorTree("conflicting simdKernel parameter", p)

  var x = default(LoopParts)
  var body = createTree()
  if autoLoop:
    let problem = parseLoop(r, x)
    if problem.len != 0: return errorTree("simdLoop: " & problem, r.body)
    var name = "simdfonyVector"
    while r.params.parameter(name) or x.index.named(name): name.add "X"
    packName.addIdent name
    pack = packName.snapshot()
    body = packLoop(x, pack, r.body)
    r.body = body.snapshot()

  let one = genSym()
  let base = genSym()
  let mid = genSym()
  let wide = genSym()
  let variable = genSym()
  let info = r.name.info
  result = createTree()
  result.withTree StmtsS, info:
    result.emitKernel kind, r, one, lane, pack, 1
    result.emitKernel kind, r, base, lane, pack, 16 div size
    result.withTree WhenS, info:
      result.withTree ElifU, info:
        result.bindSym "multiX86"
        result.withTree StmtsS, info:
          result.emitKernel kind, r, mid, lane, pack, 32 div size, "SF_MID"
          result.emitKernel kind, r, wide, lane, pack, 64 div size, "SF_WIDE"
    result.withTree kind, info:
      result.addSubtree r.name
      result.addSubtree r.exported
      result.addEmptyNode2()
      result.withTree ParamsU, info:
        for p in r.params.children: result.addSubtree p
        result.withTree ParamU, info:
          result.addIdent "simdfonyMax"
          result.addEmptyNode2()
          result.bindSym "SimdLevel"
          if autoLoop: result.addEmptyNode()
          else: result.bindSym "avx512"
      result.addSubtree r.retType
      result.addEmptyNode2()
      result.withTree StmtsS, info:
        result.withTree CallX, info:
          result.bindSym "choose"
          result.addIdent "simdfonyMax"
          result.emitCall r, one
          result.emitCall r, base
          result.emitCall r, mid
          result.emitCall r, wide

    # Distinguish an unrestricted call from an explicit ceiling (even
    # avx512): scalable vectors can be wider than every fixed version.
    if autoLoop:
      result.emitVariable kind, r, variable, x, pack
      result.withTree kind, info:
        result.addSubtree r.name
        result.addSubtree r.exported
        result.addEmptyNode2()
        result.addSubtree r.params
        result.addSubtree r.retType
        result.addEmptyNode2()
        result.withTree StmtsS, info:
          result.withTree CallX, info:
            result.bindSym "chooseVL"
            result.emitCall r, variable
            result.withTree CallX, info:
              result.bindSym "chooseLoop"
              result.addSubtree x.span
              result.emitCall r, one
              result.emitCall r, base
              result.emitCall r, mid
              result.emitCall r, wide

saveTree expand(loadPluginInput())
