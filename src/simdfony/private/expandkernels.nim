## Template plugin, run by nimony on the build host. Leave all target
## decisions and type checking to the consuming module, including when
## cross-compiling. Never parse or interpolate user code as source text.
import plugins
from lanes import laneIndices
import ".." / vectors
import trusted/selection
import accelerate, trusted/loopops
include pluginparts
include loopvalidate
include loopgen

# Resolve the spelling and size together, before entering the caller's scope.
proc bindLane(t: var NifBuilder; lane: NifCursor): int =
  if lane.kind != Ident: return 0
  case lane.identText
  of "byte", "uint8": t.bindSym "uint8"; 1
  of "int8": t.bindSym "int8"; 1
  of "uint16": t.bindSym "uint16"; 2
  of "int16": t.bindSym "int16"; 2
  of "uint32": t.bindSym "uint32"; 4
  of "int32": t.bindSym "int32"; 4
  of "float32": t.bindSym "float32"; 4
  of "uint64": t.bindSym "uint64"; 8
  of "int64": t.bindSym "int64"; 8
  of "float64": t.bindSym "float64"; 8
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

type KernelTarget = enum baseline, mid, wide

proc emitKernel(t: var NifBuilder; kind: NimonyStmt; r: Routine;
                sym: SymId; lane, pack: NifCursor; width: int; target = baseline) =
  case target
  of baseline: discard
  of mid, wide:
    t.withTree CallS, r.name.info:
      t.bindSym "specialize"
      t.addSymUse sym, r.name.info
      if target == mid: t.bindSym "midTarget"
      else: t.bindSym "wideTarget"
  t.withTree kind, r.name.info:
    t.addSymDef sym, r.name.info
    t.addEmptyNode3()
    t.addSubtree r.params
    t.addSubtree r.retType
    t.withTree PragmasU, r.name.info: t.addIdent "noinline"
    t.addEmptyNode()
    t.emitBody r, lane, pack, width

proc typeHead(n: NifCursor): NifCursor =
  # The template runs before sem. Follow just the outer constructor, not
  # its arguments (a callback may itself accept varargs).
  case n.exprKind
  of ParX, QuotedX, AtX, CmdX:
    if n.firstChild.hasMore: return typeHead(n.firstChild)
  of DotX:
    if n.arity(2): return typeHead(n.childAt(1))
  else: discard
  n

proc entryParams(params: NifCursor): NifBuilder =
  # `_` introduces no binding. Rename it only in the forwarding wrapper.
  # genSym alone won't do: parameter names must also have unique basenames.
  var fresh = "simdfonyIgnored"
  result = createTree()
  result.withTree ParamsU, params.info:
    for p in params.children:
      let param = asLocal(p)
      if param.name.named("_"):
        result.withTree ParamU, p.info:
          while params.parameter(fresh): fresh.add "X"
          result.addIdent fresh
          fresh.add "X"
          result.addEmptyNode2()
          result.addSubtree param.typ
          result.addEmptyNode()
      else: result.addSubtree p

proc emitInvocation(t: var NifBuilder; r: Routine; sym: SymId) =
  t.withTree CallX, r.name.info:
    t.addSymUse sym, r.name.info
    for p in r.params.children: t.addSubtree asLocal(p).name

proc emitCall(t: var NifBuilder; r: Routine; sym: SymId) =
  # Always return a value directly from its branch. Borrowing from a case
  # expression fails even when the borrow is hidden behind a type alias.
  if r.retType.kind == DotToken or r.retType.typeKind == VoidT or r.retType.typeHead.named("void"):
    t.emitInvocation r, sym
  else:
    t.withTree RetS, r.name.info: t.emitInvocation r, sym

type
  EntryKind = enum kernelEntry, loopEntry, cappedEntry, scalableEntry
  Variants = object
    one, base, mid, wide, variable: SymId

proc emitChoices(t: var NifBuilder; r: Routine; v: Variants) =
  t.emitCall r, v.one
  t.emitCall r, v.base
  t.emitCall r, v.mid
  t.emitCall r, v.wide

proc emitEntry(t: var NifBuilder; kind: NimonyStmt; r: Routine; v: Variants;
               entry: EntryKind; span: NifCursor) =
  let info = r.name.info
  t.withTree kind, info:
    t.addSubtree r.name
    t.addSubtree r.exported
    t.addEmptyNode2()
    if entry == scalableEntry:
      t.addSubtree r.params
    else:
      t.withTree ParamsU, info:
        for p in r.params.children: t.addSubtree p
        t.withTree ParamU, info:
          t.addIdent "simdfonyMax"
          t.addEmptyNode2()
          t.bindSym "SimdLevel"
          if entry == cappedEntry: t.addEmptyNode()
          else: t.bindSym "avx512"
    t.addSubtree r.retType
    t.addEmptyNode2()
    t.withTree StmtsS, info:
      if entry != kernelEntry:
        for p in r.params.children:
          let input = asLocal(p)
          if inputSpan(input.typ):
            t.withTree CallS, info:
              t.bindSym "checkLoopInput"
              t.addSubtree span
              t.addSubtree input.name
      t.withTree CallX, info:
        if entry == scalableEntry:
          t.bindSym "chooseVL"
          t.emitCall r, v.variable
          t.withTree CallX, info:
            t.bindSym "chooseLoop"
            t.addSubtree span
            t.bindSym "avx512"
            t.emitChoices r, v
        else:
          if entry != kernelEntry:
            t.bindSym "chooseLoop"
            t.addSubtree span
          else: t.bindSym "choose"
          t.addIdent "simdfonyMax"
          t.emitChoices r, v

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
  var boundLane = createTree()
  let size = boundLane.bindLane(lane)
  if size == 0: return errorTree("simdKernel needs a built-in SIMD lane type", lane)
  lane = boundLane.snapshot()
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
    if param.typ.typeKind == VarargsT or param.typ.typeHead.named("varargs"):
      return errorTree("simdKernel: varargs would conflict with the trailing SIMD ceiling", p)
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
    body = packLoop(x, pack, fitsNative(x.rhs))
    r.body = body.snapshot()

  var wrapper = r
  var forwarded = createTree()
  if r.params.parameter("_"):
    forwarded = entryParams(r.params)
    wrapper.params = forwarded.snapshot()

  let v = Variants(one: genSym(), base: genSym(), mid: genSym(), wide: genSym(), variable: genSym())
  let info = r.name.info
  result = createTree()
  result.withTree StmtsS, info:
    if autoLoop:
      result.withTree CallS, info:
        result.bindSym "requireFloat32"
        result.addSubtree laneName.snapshot()
        result.addSubtree asLocal(r.params.firstChild).typ.firstChild
    result.emitKernel kind, r, v.one, lane, pack, 1
    result.emitKernel kind, r, v.base, lane, pack, 16 div size
    result.withTree WhenS, info:
      result.withTree ElifU, info:
        if autoLoop: result.bindSym "wideLoops"
        else: result.bindSym "multiX86"
        result.withTree StmtsS, info:
          result.emitKernel kind, r, v.mid, lane, pack, 32 div size, mid
          result.emitKernel kind, r, v.wide, lane, pack, 64 div size, wide
    if not autoLoop:
      result.emitEntry kind, wrapper, v, kernelEntry, pack
    else:
      # Only a scalable target needs two overloads: omitting the ceiling
      # must be distinguishable from explicitly requesting even avx512.
      result.withTree WhenS, info:
        result.withTree ElifU, info:
          result.bindSym "scalableKernels"
          result.withTree StmtsS, info:
            result.emitVariable kind, r, v.variable, x, pack
            result.emitEntry kind, wrapper, v, cappedEntry, x.span
            result.emitEntry kind, wrapper, v, scalableEntry, x.span
        result.withTree ElseU, info:
          result.withTree StmtsS, info:
            result.emitEntry kind, wrapper, v, loopEntry, x.span

saveTree expand(loadPluginInput())
