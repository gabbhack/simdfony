## Validate the *entire* scalar grammar before replacing one subexpression.
## In particular a read of a neighbour must never turn into a broadcast.
import ".." / blocks

type LoopParts = object
  params, span, index, rhs: NifCursor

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

proc valid(x: LoopParts; n: NifCursor): bool =
  if n.kind == Ident:
    return not n.named(x.span.identText) and x.params.parameter(n.identText)
  case n.exprKind
  of AtX: x.current(n)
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

proc parseLoop(r: Routine; x: var LoopParts): string =
  if r.retType.kind != DotToken or not r.params.firstChild.hasMore:
    return "expected a void routine with a mutable float32 span"
  x.params = r.params
  let first = asLocal(r.params.firstChild)
  x.span = first.name
  if first.typ.typeKind != MutT or not first.typ.arity(1):
    return "first argument must be var openArray[float32]"
  let shape = first.typ.firstChild
  if shape.typeKind != AtT or not shape.arity(2) or not shape.firstChild.named("openArray") or
      not shape.childAt(1).named("float32"):
    return "first argument must be var openArray[float32]"
  var rest = r.params.firstChild
  skip rest
  while rest.hasMore:
    if not asLocal(rest).typ.named("float32"): return "only float32 scalar parameters are allowed"
    skip rest
  if not r.body.arity(1) or r.body.firstChild.stmtKind != ForS: return "expected one for loop"
  let loop = asForStmt(r.body.firstChild)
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
  if x.index.kind != Ident or r.params.parameter(x.index.identText):
    return "loop index cannot shadow a parameter"
  if not loop.body.arity(1) or loop.body.firstChild.stmtKind != AsgnS:
    return "expected one assignment"
  let a = loop.body.firstChild
  if not a.arity(2) or not x.current(a.firstChild): return "write only to span[i]"
  x.rhs = a.childAt(1)
  if not x.valid(x.rhs): return "use only span[i], parameters, f32 literals and + - * /"
  ""

proc packExpr(t: var NifBuilder; x: LoopParts; pack, n: NifCursor; variable = false) =
  case n.exprKind
  of AtX: t.addSubtree x.index
  of ParX: t.packExpr x, pack, n.firstChild, variable
  of PrefixX, InfixX:
    t.withTree CallX, n.info:
      if variable:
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
      t.packExpr x, pack, n.childAt(1), variable
      if n.exprKind == InfixX: t.packExpr x, pack, n.childAt(2), variable
  else:
    t.withTree CallX, n.info:
      if variable: t.bindSym "vlFill"
      else: t.bindSym "splat"
      t.addSubtree pack
      t.addSubtree n

proc hasLiteral(n: NifCursor): bool =
  # Nimony e5cbbd77 can broadcast the *low bits of a double* for a
  # float32 literal in a vectorized loop, e.g. 3.25'f32 becomes 0.
  if n.exprKind == SufX: return true
  if n.kind == TagLit:
    for child in n.children:
      if child.hasLiteral: return true
  false

proc emitMap(t: var NifBuilder; x: LoopParts; pack: NifCursor) =
  t.withTree StmtsS, x.rhs.info:
    t.withTree CallS, x.rhs.info:
      t.bindSym "simdMap"
      t.addSubtree pack
      t.addSubtree x.span
      t.addSubtree x.index
      t.packExpr x, pack, x.rhs

proc packLoop(x: LoopParts; pack, original: NifCursor): NifBuilder =
  result = createTree()
  if x.rhs.hasLiteral:
    result.emitMap x, pack
  else:
    result.withTree StmtsS, x.rhs.info:
      result.withTree WhenS, x.rhs.info:
        result.withTree ElifU, x.rhs.info:
          result.bindSym "nativeLoop"
          result.addSubtree original
        result.withTree ElseU, x.rhs.info:
          result.emitMap x, pack

proc emitVariable(t: var NifBuilder; kind: NimonyStmt; r: Routine;
                  sym: SymId; x: LoopParts; count: NifCursor) =
  # The same fresh name used for the fixed-width type is available here
  # for the number of active lanes. Neither ever leaves its specialization.
  let info = r.name.info
  t.withTree WhenS, info:
    t.withTree ElifU, info:
      t.bindSym "scalableKernels"
      t.withTree StmtsS, info:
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
              t.bindSym "mapVL"
              t.addSubtree x.span
              t.addSubtree count
              t.addSubtree x.index
              t.packExpr x, count, x.rhs, true
