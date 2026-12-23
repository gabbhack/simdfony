## Template plugin, run by nimony on the build host. Leave all target
## decisions and type checking to the consuming module, including when
## cross-compiling. Never parse or interpolate user code as source text.
import plugins
import ".." / vectors
import selection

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
      t.addStrLit target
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
  let lane = arg
  let size = laneSize(lane)
  if size == 0: return errorTree("simdKernel needs a built-in SIMD lane type", lane)
  skip arg
  let pack = arg
  if pack.kind != Ident: return errorTree("expected an identifier for the pack", pack)
  skip arg
  if arg.stmtKind != StmtsS: return errorTree("simdKernel expects a routine block", arg)
  var c = arg.firstChild
  if not c.hasMore or c.stmtKind notin {FuncS, ProcS}:
    return errorTree("expected one func or proc", arg)
  let kind = c.stmtKind
  let r = asRoutine(c)
  skip c
  if c.hasMore: return errorTree("expected one func or proc", c)
  if r.name.kind != Ident or r.typevars.kind != DotToken or r.pragmas.kind != DotToken or
      r.body.stmtKind != StmtsS or r.params.otherKind != ParamsU:
    return errorTree("expected a named non-generic kernel with a body and no pragmas", r.name)
  for p in r.params.children:
    let param = asLocal(p)
    if param.name.kind != Ident or param.val.kind != DotToken or param.pragmas.kind != DotToken:
      return errorTree("expected plain parameters without defaults", p)
    if param.name.identText == "simdfonyMax" or param.name.identText == pack.identText:
      return errorTree("conflicting simdKernel parameter", p)

  let one = genSym()
  let base = genSym()
  let mid = genSym()
  let wide = genSym()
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
          result.bindSym "avx512"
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

saveTree expand(loadPluginInput())
