## Recognize exactly `for x in span: keep x <op> key`. No call sites,
## globals, overloaded comparisons or access to the output inside a predicate.
import plugins, filterloops, trusted/[selection, predicates]
include pluginparts

proc byteType(t: NifCursor): bool = t.named("byte") or t.named("uint8")

proc bindTest(t: var NifBuilder; op: NifCursor): bool =
  if op.kind != Ident: return false
  case op.identText
  of "==": t.bindSym "testEq"
  of "!=": t.bindSym "testNe"
  of "<": t.bindSym "testLt"
  of "<=": t.bindSym "testLe"
  of ">": t.bindSym "testGt"
  of ">=": t.bindSym "testGe"
  else: return false
  true

proc expand(n: NifCursor): NifBuilder =
  let body = callArgs(n)
  var fn = body
  if not n.arity(2) or not (onlyStatement(body, FuncS, fn) or onlyStatement(body, ProcS, fn)):
    return errorTree("simdFilter: expected one func or proc", n)
  let r = asRoutine(fn)
  if r.name.kind != Ident or r.typevars.kind != DotToken or not r.retType.named("int") or
      not (r.pragmas.kind == DotToken or (r.pragmas.otherKind == PragmasU and r.pragmas.arity(0))) or
      r.params.otherKind != ParamsU or not (r.params.arity(1) or r.params.arity(2)):
    return errorTree("simdFilter: expected a plain byte filter returning int", fn)
  for p in r.params.children:
    let a = asLocal(p)
    if a.name.kind != Ident or a.name.named("_") or a.val.kind != DotToken or a.pragmas.kind != DotToken:
      return errorTree("simdFilter: expected plain named parameters", p)
  let dst = asLocal(r.params.firstChild)
  if dst.typ.typeKind != MutT or not dst.typ.arity(1):
    return errorTree("simdFilter: expected var openArray[byte]", dst.typ)
  let span = dst.typ.firstChild
  if span.typeKind != AtT or not span.arity(2) or not span.firstChild.named("openArray") or
      not span.childAt(1).byteType:
    return errorTree("simdFilter: expected var openArray[byte]", span)
  var loop = r.body
  if not onlyStatement(r.body, ForS, loop): return errorTree("simdFilter: expected one loop", r.body)
  let f = asForStmt(loop)
  if not f.iter.named(dst.name.identText) or f.vars.otherKind != UnpackflatU or not f.vars.arity(1) or
      f.vars.firstChild.stmtKind != LetS: return errorTree("simdFilter: iterate over the destination", loop)
  let item = asLocal(f.vars.firstChild).name
  if item.kind != Ident or item.named("_") or r.params.parameter(item.identText):
    return errorTree("simdFilter: expected a fresh item name", item)
  var keep = f.body
  if not (onlyStatement(f.body, CmdS, keep) or onlyStatement(f.body, CallS, keep)) or
      not keep.arity(2) or not keep.firstChild.named("keep"):
    return errorTree("simdFilter: expected one keep predicate", f.body)
  let test = keep.childAt(1)
  var comparison = createTree()
  if test.exprKind != InfixX or not test.arity(3) or not test.childAt(1).named(item.identText) or
      not comparison.bindTest(test.firstChild):
    return errorTree("simdFilter: expected item == != < <= > >= key", test)
  let rhs = test.childAt(2)
  var lane = span.childAt(1)
  if r.params.arity(2):
    let arg = asLocal(r.params.childAt(1))
    if not arg.typ.byteType or not rhs.named(arg.name.identText) or arg.name.named(dst.name.identText):
      return errorTree("simdFilter: expected the byte parameter on the right", rhs)
    lane = arg.typ
  elif rhs.exprKind != SufX or not rhs.arity(2) or rhs.firstChild.kind != UIntLit or
      rhs.firstChild.uintValue > 255 or rhs.childAt(1).kind != StrLit or rhs.childAt(1).stringValue != "u8":
    return errorTree("simdFilter: expected a u8 literal on the right", rhs)

  let op = comparison.snapshot()
  let leaf = genSym()
  let info = r.name.info
  result = createTree()
  result.withTree StmtsS, info:
    result.withTree CallS, info:
      result.bindSym "requireBytes"
      result.addSubtree span
      result.addSubtree lane
      result.addSubtree r.retType
    result.withTree WhenS, info:
      result.withTree ElifU, info:
        result.bindSym "hasFilterTarget"
        result.withTree StmtsS, info:
          result.withTree CallS, info:
            result.bindSym "specialize"
            result.addSymUse leaf, info
            result.bindSym "filterTarget"
          result.withTree FuncS, info:
            result.addSymDef leaf, info
            result.addEmptyNode3()
            result.addSubtree r.params
            result.addSubtree r.retType
            result.withTree PragmasU, info: result.addIdent "noinline"
            result.addEmptyNode()
            result.withTree StmtsS, info:
              result.withTree CallS, info:
                result.bindSym "wideFilter"
                result.addSubtree dst.name
                result.addSubtree rhs
                result.addSubtree op
    result.withTree fn.stmtKind, info:
      result.addSubtree r.name
      result.addSubtree r.exported
      result.addEmptyNode2()
      result.addSubtree r.params
      result.addSubtree r.retType
      result.addEmptyNode2()
      result.withTree StmtsS, info:
        result.withTree CallS, info:
          result.bindSym "selectFilter"
          result.addSubtree dst.name
          result.addSubtree rhs
          result.addSubtree op
          result.withTree CallX, info:
            result.addSymUse leaf, info
            for p in r.params.children: result.addSubtree asLocal(p).name

saveTree expand(loadPluginInput())
