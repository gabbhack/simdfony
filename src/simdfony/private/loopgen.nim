## Validate the *entire* scalar grammar before replacing one subexpression.
## In particular a read of a neighbour must never turn into a broadcast.
import ".." / blocks
import loopmaps

type LoopParts = object
  params, span, loop, index, rhs: NifCursor
  multi: bool

proc arity(n: NifCursor; count: int): bool =
  var k = 0
  for child in n.children: inc k
  n.kind == TagLit and k == count

proc childAt(n: NifCursor; i: int): NifCursor =
  # Only called after checking the parent shape and arity.
  result = n.firstChild
  for k in 0 ..< i: skip result

proc named(n: NifCursor; name: string): bool =
  n.kind == Ident and n.identText == name

proc current(x: LoopParts; n: NifCursor): bool =
  n.exprKind == AtX and n.arity(2) and n.firstChild.named(x.span.identText) and
    n.childAt(1).named(x.index.identText)

proc parameter(params: NifCursor; name: string): bool =
  for p in params.children:
    if asLocal(p).name.named(name): return true
  false

proc inputSpan(typ: NifCursor): bool =
  typ.typeKind == AtT and typ.arity(2) and typ.firstChild.named("openArray") and
    typ.childAt(1).named("float32")

proc parameterOfKind(x: LoopParts; name: NifCursor; span: bool): bool =
  if name.kind != Ident or name.named("_"): return false
  for p in x.params.children:
    let arg = asLocal(p)
    if arg.name.named(name.identText):
      if span: return inputSpan(arg.typ)
      return arg.typ.named("float32")
  false

proc valid(x: LoopParts; n: NifCursor): bool =
  if n.kind == Ident:
    return x.parameterOfKind(n, false)
  case n.exprKind
  of AtX:
    x.current(n) or (n.arity(2) and n.childAt(1).named(x.index.identText) and
      x.parameterOfKind(n.firstChild, true))
  of SufX:
    n.arity(2) and n.firstChild.kind == FloatLit and n.childAt(1).kind == StrLit and
      n.childAt(1).stringValue == "f32"
  of ParX: n.arity(1) and x.valid(n.firstChild)
  of PrefixX: n.arity(2) and n.firstChild.named("-") and x.valid(n.childAt(1))
  of InfixX:
    if not n.arity(3) or n.firstChild.kind != Ident: return false
    case n.firstChild.identText
    of "+", "-", "*", "/": x.valid(n.childAt(1)) and x.valid(n.childAt(2))
    else: false
  else: false

proc onlyStatement(body: NifCursor; expected: NimonyStmt; statement: var NifCursor): bool =
  # Doc comments are retained as nodes by Nifler. Ignore only those, not
  # extra executable statements before or after the one we can lift.
  if body.stmtKind != StmtsS: return false
  result = false
  for node in body.children:
    if node.stmtKind != CommentS:
      if result or node.stmtKind != expected: return false
      statement = node
      result = true

proc parseLoop(r: Routine; x: var LoopParts): string =
  if r.retType.kind != DotToken or not r.params.firstChild.hasMore:
    return "expected a void routine with a mutable float32 span"
  x.params = r.params
  let first = asLocal(r.params.firstChild)
  x.span = first.name
  if x.span.named("_"): return "expected a named span"
  if first.typ.typeKind != MutT or not first.typ.arity(1):
    return "first argument must be var openArray[float32]"
  let shape = first.typ.firstChild
  if not inputSpan(shape):
    return "first argument must be var openArray[float32]"
  var rest = r.params.firstChild
  skip rest
  while rest.hasMore:
    let param = asLocal(rest)
    if inputSpan(param.typ):
      x.multi = true
      if param.name.named("_"): return "expected a named input span"
    elif not param.typ.named("float32"): return "expected float32 or openArray[float32] input"
    skip rest
  if not onlyStatement(r.body, ForS, x.loop): return "expected one for loop"
  let loop = asForStmt(x.loop)
  let it = loop.iter
  if it.exprKind != InfixX or not it.arity(3) or not it.firstChild.named("..<") or
      it.childAt(1).kind != IntLit or it.childAt(1).intValue != 0:
    return "expected range 0 ..< span.len"
  let last = it.childAt(2)
  if last.exprKind != DotX or not last.arity(2) or not last.firstChild.named(x.span.identText) or
      not last.childAt(1).named("len"): return "expected range 0 ..< span.len"
  if loop.vars.otherKind != UnpackflatU or not loop.vars.arity(1) or
      loop.vars.firstChild.stmtKind != LetS: return "expected one loop index"
  x.index = asLocal(loop.vars.firstChild).name
  if x.index.kind != Ident or x.index.named("_"): return "expected a named loop index"
  if r.params.parameter(x.index.identText):
    return "loop index cannot shadow a parameter"
  var a = loop.body
  if not onlyStatement(loop.body, AsgnS, a):
    return "expected one assignment"
  if not a.arity(2) or not x.current(a.firstChild): return "write only to span[i]"
  x.rhs = a.childAt(1)
  if not x.valid(x.rhs): return "use only span[i], parameters, f32 literals and + - * /"
  ""

type LoopMode = enum fixedPack, scalablePack, nativeArray

proc emitExpr(t: var NifBuilder; x: LoopParts; pack, n: NifCursor; mode: LoopMode) =
  case n.exprKind
  of AtX:
    if mode == nativeArray:
      t.withTree CallX, n.info:
        t.bindSym "[]"
        t.addSubtree n.firstChild
        t.addSubtree x.index
    elif x.multi:
      t.withTree CallX, n.info:
        if mode == scalablePack: t.bindSym "vlInput"
        else: t.bindSym "loopRead"
        t.addSubtree pack
        t.addSubtree n.firstChild
        t.addSubtree x.index
    else: t.addSubtree x.index
  of ParX: t.emitExpr x, pack, n.firstChild, mode
  of PrefixX, InfixX:
    t.withTree CallX, n.info:
      if mode == scalablePack:
        case n.firstChild.identText
        of "+": t.bindSym "vlPlus"
        of "-":
          if n.exprKind == PrefixX: t.bindSym "vlNegate"
          else: t.bindSym "vlMinus"
        of "*": t.bindSym "vlTimes"
        else: t.bindSym "vlRatio"
        t.addSubtree pack # active lane count, not a type
      else:
        case n.firstChild.identText
        of "+": t.bindSym "+"
        of "-": t.bindSym "-"
        of "*": t.bindSym "*"
        else: t.bindSym "/"
      t.emitExpr x, pack, n.childAt(1), mode
      if n.exprKind == InfixX: t.emitExpr x, pack, n.childAt(2), mode
  else:
    if mode == nativeArray: t.addSubtree n
    else:
      t.withTree CallX, n.info:
        if mode == scalablePack: t.bindSym "vlFill"
        else: t.bindSym "splat"
        t.addSubtree pack
        t.addSubtree n

const nativeBudget = 5 # One load, two broadcasts, a multiply and an add.

proc nativeCost(n: NifCursor): int =
  # Count loads, broadcasts and arithmetic temporaries conservatively: the
  # pinned Arkham cannot spill a vector, and literal broadcasts may use the
  # low bits of a double (e.g. 3.25'f32 becomes 0). Keep affine loops (5).
  case n.exprKind
  of AtX: 1
  of ParX: nativeCost(n.firstChild)
  of PrefixX: 1 + nativeCost(n.childAt(1))
  of InfixX: 1 + nativeCost(n.childAt(1)) + nativeCost(n.childAt(2))
  of SufX: nativeBudget + 1
  else: 1

proc emitArrayLoop(t: var NifBuilder; x: LoopParts; pack: NifCursor) =
  # Copy only the index declaration. Re-emitting the original loop would
  # allow caller-defined len, range or arithmetic to change the semantics.
  let info = x.rhs.info
  t.withTree StmtsS, info:
    t.withTree ForS, info:
      t.withTree CallX, info:
        t.bindSym "laneIndices"
        t.addIntLit 0
        t.withTree CallX, info:
          t.bindSym "len"
          t.addSubtree x.span
      t.addSubtree asForStmt(x.loop).vars
      t.withTree StmtsS, info:
        t.withTree CallS, info:
          t.bindSym "[]="
          t.addSubtree x.span
          t.addSubtree x.index
          t.emitExpr x, pack, x.rhs, nativeArray

proc emitMap(t: var NifBuilder; x: LoopParts; pack: NifCursor) =
  t.withTree StmtsS, x.rhs.info:
    t.withTree CallS, x.rhs.info:
      if x.multi: t.bindSym "mapInputs"
      else: t.bindSym "simdMap"
      t.addSubtree pack
      t.addSubtree x.span
      t.addSubtree x.index
      t.emitExpr x, pack, x.rhs, fixedPack

proc packLoop(x: LoopParts; pack: NifCursor): NifBuilder =
  result = createTree()
  if x.rhs.nativeCost > nativeBudget:
    result.emitMap x, pack
  else:
    result.withTree StmtsS, x.rhs.info:
      result.withTree WhenS, x.rhs.info:
        result.withTree ElifU, x.rhs.info:
          result.bindSym "nativeLoop"
          result.emitArrayLoop x, pack
        result.withTree ElseU, x.rhs.info:
          result.emitMap x, pack

proc emitVariable(t: var NifBuilder; kind: NimonyStmt; r: Routine;
                  sym: SymId; x: LoopParts; count: NifCursor) =
  # The same fresh name used for the fixed-width type is available here
  # for the number of active lanes. Neither ever leaves its specialization.
  let info = r.name.info
  t.withTree CallS, info:
    t.bindSym "vectorTarget"
    t.addSymUse sym, info
  t.withTree kind, info:
    t.addSymDef sym, info
    t.addEmptyNode3()
    t.addSubtree r.params
    t.addSubtree r.retType
    t.withTree PragmasU, info: t.addIdent "noinline"
    t.addEmptyNode()
    t.withTree StmtsS, info:
      t.withTree CallS, x.rhs.info:
        if x.multi: t.bindSym "mapVLInputs"
        else: t.bindSym "mapVL"
        t.addSubtree x.span
        t.addSubtree count
        t.addSubtree x.index
        t.emitExpr x, count, x.rhs, scalablePack
