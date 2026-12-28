## Single-pass NIF parser and strict validator producing a closed MapSpec IR.
## Host-only (included by the simdLoop compiler plugin). Never performs a
## float64 or string round-trip for 'f32 literals; never silently broadcasts
## unknown AST nodes.

type
  ParamRole* = enum
    prDst ## First parameter: var openArray[float32]
    prInput ## Read-only slice parameter: openArray[float32]
    prScalar ## Scalar parameter: float32 (may be `_` if unused)

  MapParam* = object
    role*: ParamRole
    name*: NifCursor
    typ*: NifCursor
    node*: NifCursor
    info*: LineInfo
    isDiscard*: bool

  MapNodeKind* = enum
    mnRead ## read(paramId): dst[i] or input[i]
    mnScalar ## scalar(paramId): float32 parameter
    mnLiteralF32 ## literalF32(originalToken): SufX(FloatLit, "f32")
    mnNeg ## neg(lhs)
    mnAdd ## add(lhs, rhs)
    mnSub ## sub(lhs, rhs)
    mnMul ## mul(lhs, rhs)
    mnDiv ## div(lhs, rhs)

  MapNode* = object
    kind*: MapNodeKind
    info*: LineInfo
    paramId*: int ## Valid for mnRead and mnScalar
    litToken*: NifCursor ## Valid for mnLiteralF32 (original SufX cursor)
    lhs*, rhs*: int ## Child indices into MapSpec.nodes

  StyleCheckKind* = enum
    scRequireIgnoreStyle ## Fail if client module does NOT enable ignoreStyle
    scForbidIgnoreStyle ## Fail if client module DOES enable ignoreStyle

  StyleCheck* = object
    kind*: StyleCheckKind
    msg*: string
    info*: LineInfo

  MapSpec* = object
    routineKind*: NimonyStmt ## FuncS or ProcS
    name*: NifCursor
    exported*: NifCursor
    paramsCursor*: NifCursor
    params*: seq[MapParam]
    indexName*: NifCursor
    info*: LineInfo
    bodyInfo*: LineInfo
    nodes*: seq[MapNode]
    root*: int
    readsDst*: bool
    inputCount*: int
    hasLiterals*: bool
    distinctReadSpans*: int
    hasWith*: bool
    withName*: NifCursor
    styleChecks*: seq[StyleCheck]

  MapParseResult* = object
    ok*: bool
    spec*: MapSpec
    errMsg*: string
    errAt*: NifCursor

proc arity(n: NifCursor, count: int): bool =
  var k = 0
  for child in n.children:
    inc k
  n.kind == TagLit and k == count

proc childAt(n: NifCursor, i: int): NifCursor =
  result = n.firstChild
  for k in 0 ..< i:
    skip result

proc named(n: NifCursor, name: string): bool =
  n.kind == Ident and n.identText == name

proc normalizeStyleIdent*(s: string): string =
  ## Exact Nimony ignoreStyle identifier rule (identstyle.nim): preserves s[0],
  ## lowercases ASCII uppercase in s[1..^1], and strips underscores.
  result = newStringOfCap(s.len)
  if s.len == 0:
    return
  result.add s[0]
  for i in 1 ..< s.len:
    let ch = s[i]
    if ch == '_':
      continue
    if ch >= 'A' and ch <= 'Z':
      result.add chr(ord(ch) + (ord('a') - ord('A')))
    else:
      result.add ch

proc normalizeIdent*(s: string): string =
  ## Conservative full style-insensitive normalization (ASCII lowercase all chars
  ## + strip `_`) for generated internal locals so they never shadow user names.
  result = newStringOfCap(s.len)
  for ch in s:
    if ch == '_':
      continue
    if ch >= 'A' and ch <= 'Z':
      result.add chr(ord(ch) + (ord('a') - ord('A')))
    else:
      result.add ch

proc sameStyleIdent*(a, b: string): bool =
  normalizeStyleIdent(a) == normalizeStyleIdent(b)

proc namedStyleInsensitive*(n: NifCursor, name: string): bool =
  n.kind == Ident and normalizeIdent(n.identText) == normalizeIdent(name)

proc hasParamNamed*(spec: MapSpec, name: string): bool =
  for p in spec.params:
    if not p.isDiscard and p.name.named(name):
      return true
  false

proc hasParamStyle*(spec: MapSpec, name: string): bool =
  let norm = normalizeStyleIdent(name)
  for p in spec.params:
    if not p.isDiscard and normalizeStyleIdent(p.name.identText) == norm:
      return true
  false

proc hasParamStyleInsensitive*(spec: MapSpec, name: string): bool =
  let norm = normalizeIdent(name)
  for p in spec.params:
    if not p.isDiscard and normalizeIdent(p.name.identText) == norm:
      return true
  false

proc findParamExact(spec: MapSpec, name: string): int =
  for i in 0 ..< spec.params.len:
    if not spec.params[i].isDiscard and spec.params[i].name.named(name):
      return i
  -1

proc findParamStyle(spec: MapSpec, name: string): int =
  let norm = normalizeStyleIdent(name)
  for i in 0 ..< spec.params.len:
    if not spec.params[i].isDiscard and
        normalizeStyleIdent(spec.params[i].name.identText) == norm:
      return i
  -1

proc addStyleCheck(
    spec: var MapSpec, kind: StyleCheckKind, msg: string, info: LineInfo
) =
  spec.styleChecks.add StyleCheck(kind: kind, msg: msg, info: info)

proc matchIdent(spec: var MapSpec, n: NifCursor, target, errMsg: string): bool =
  if n.kind != Ident:
    return false
  if n.identText == target:
    return true
  if sameStyleIdent(n.identText, target):
    spec.addStyleCheck(scRequireIgnoreStyle, errMsg, n.info)
    return true
  false

proc typeHead(n: NifCursor): NifCursor =
  case n.exprKind
  of ParX, QuotedX, AtX, CmdX:
    if n.firstChild.hasMore:
      return typeHead(n.firstChild)
  of DotX:
    if n.arity(2):
      return typeHead(n.childAt(1))
  else:
    discard
  n

proc isFloat32ScalarType(spec: var MapSpec, typ: NifCursor): bool =
  if typ.kind != Ident:
    return false
  if typ.identText == "float32":
    return true
  if sameStyleIdent(typ.identText, "float32"):
    spec.addStyleCheck(
      scRequireIgnoreStyle, "expected float32 or openArray[float32] input", typ.info
    )
    return true
  false

proc isFloat32OpenArray(spec: var MapSpec, typ: NifCursor, errMsg: string): bool =
  if typ.typeKind != AtT or not typ.arity(2):
    return false
  let outer = typ.firstChild
  let elem = typ.childAt(1)
  if outer.kind != Ident or elem.kind != Ident:
    return false
  if not sameStyleIdent(outer.identText, "openArray") or
      not sameStyleIdent(elem.identText, "float32"):
    return false
  if outer.identText != "openArray":
    spec.addStyleCheck(scRequireIgnoreStyle, errMsg, outer.info)
  if elem.identText != "float32":
    spec.addStyleCheck(scRequireIgnoreStyle, errMsg, elem.info)
  true

proc parseFail(msg: string, at: NifCursor): MapParseResult =
  MapParseResult(ok: false, errMsg: msg, errAt: at)

proc onlyStatementStrict(
    body: NifCursor,
    expected: set[NimonyStmt],
    missingMsg, extraMsg: string,
    stmtOut: var NifCursor,
    errMsg: var string,
    errAt: var NifCursor,
): bool =
  if body.stmtKind != StmtsS:
    errMsg = missingMsg
    errAt = body
    return false
  var found = false
  for node in body.children:
    if node.stmtKind == CommentS:
      continue
    if found:
      errMsg = extraMsg
      errAt = node
      return false
    if node.stmtKind notin expected:
      errMsg = missingMsg
      errAt = node
      return false
    stmtOut = node
    found = true
  if not found:
    errMsg = missingMsg
    errAt = body
    return false
  true

proc parseExprNode(
    spec: var MapSpec,
    n: NifCursor,
    idxName: string,
    seenSpans: var seq[bool],
    errMsg: var string,
    errAt: var NifCursor,
): int =
  if n.kind == Ident:
    if n.named("_"):
      errMsg = "discard '_' cannot be read"
      errAt = n
      return -1
    if n.named(idxName):
      errMsg = "loop index cannot be used as an expression value"
      errAt = n
      return -1
    var pid = spec.findParamExact(n.identText)
    if pid < 0:
      if sameStyleIdent(n.identText, idxName):
        errMsg = "loop index cannot be used as an expression value"
        errAt = n
        return -1
      pid = spec.findParamStyle(n.identText)
      if pid < 0:
        errMsg =
          "unknown identifier '" & n.identText &
          "' (only parameters and 'f32 literals are allowed)"
        errAt = n
        return -1
      spec.addStyleCheck(
        scRequireIgnoreStyle,
        "unknown identifier '" & n.identText &
          "' (only parameters and 'f32 literals are allowed)",
        n.info,
      )
    if spec.params[pid].role != prScalar:
      errMsg =
        "span parameter '" & n.identText & "' must be indexed as " & n.identText & "[" &
        idxName & "]"
      errAt = n
      return -1
    result = spec.nodes.len
    spec.nodes.add MapNode(kind: mnScalar, info: n.info, paramId: pid, lhs: -1, rhs: -1)
    return

  case n.exprKind
  of AtX:
    if not n.arity(2):
      errMsg = "invalid indexing expression"
      errAt = n
      return -1
    let base = n.firstChild
    let sub = n.childAt(1)
    if base.kind != Ident:
      errMsg = "only span parameters may be indexed"
      errAt = base
      return -1
    var pid = spec.findParamExact(base.identText)
    if pid < 0:
      pid = spec.findParamStyle(base.identText)
      if pid >= 0:
        spec.addStyleCheck(
          scRequireIgnoreStyle, "only span parameters may be indexed", base.info
        )
    if pid < 0 or spec.params[pid].role == prScalar:
      errMsg = "only span parameters may be indexed"
      errAt = base
      return -1
    if not spec.matchIdent(
      sub, idxName, "only current index access [" & idxName & "] is supported"
    ):
      errMsg = "only current index access [" & idxName & "] is supported"
      errAt = sub
      return -1
    if pid == 0:
      spec.readsDst = true
    if not seenSpans[pid]:
      seenSpans[pid] = true
      inc spec.distinctReadSpans
    result = spec.nodes.len
    spec.nodes.add MapNode(kind: mnRead, info: n.info, paramId: pid, lhs: -1, rhs: -1)
  of SufX:
    if n.arity(2) and n.firstChild.kind == FloatLit and n.childAt(1).kind == StrLit and
        n.childAt(1).stringValue == "f32":
      spec.hasLiterals = true
      result = spec.nodes.len
      spec.nodes.add MapNode(
        kind: mnLiteralF32, info: n.info, paramId: -1, litToken: n, lhs: -1, rhs: -1
      )
    else:
      errMsg = "only float32 literals with 'f32 suffix are supported"
      errAt = n
      return -1
  of ParX:
    if not n.arity(1):
      errMsg = "invalid parenthesized expression"
      errAt = n
      return -1
    result = parseExprNode(spec, n.firstChild, idxName, seenSpans, errMsg, errAt)
  of PrefixX:
    if not n.arity(2) or not n.firstChild.named("-"):
      errMsg = "only unary '-' operator is supported"
      errAt = n
      return -1
    let a = parseExprNode(spec, n.childAt(1), idxName, seenSpans, errMsg, errAt)
    if a < 0:
      return -1
    result = spec.nodes.len
    spec.nodes.add MapNode(kind: mnNeg, info: n.info, paramId: -1, lhs: a, rhs: -1)
  of InfixX:
    if not n.arity(3) or n.firstChild.kind != Ident:
      errMsg = "unsupported binary operator"
      errAt = n
      return -1
    let opCursor = n.firstChild
    var opKind = mnAdd
    case opCursor.identText
    of "+":
      opKind = mnAdd
    of "-":
      opKind = mnSub
    of "*":
      opKind = mnMul
    of "/":
      opKind = mnDiv
    else:
      errMsg = "only +, -, *, / operators are supported"
      errAt = opCursor
      return -1
    let a = parseExprNode(spec, n.childAt(1), idxName, seenSpans, errMsg, errAt)
    if a < 0:
      return -1
    let b = parseExprNode(spec, n.childAt(2), idxName, seenSpans, errMsg, errAt)
    if b < 0:
      return -1
    result = spec.nodes.len
    spec.nodes.add MapNode(kind: opKind, info: n.info, paramId: -1, lhs: a, rhs: b)
  else:
    if n.kind == FloatLit:
      errMsg = "untyped float literal requires explicit 'f32 suffix"
    elif n.exprKind == CallX:
      errMsg = "function calls are not supported inside simdLoop"
    else:
      errMsg =
        "use only span[i], float32 parameters, 'f32 literals, unary -, and + - * /"
    errAt = n
    return -1

proc parseMapSpec*(n: NifCursor): MapParseResult =
  var arg = callArgs(n)
  var spec = default(MapSpec)

  if n.arity(2):
    spec.hasWith = false
  elif n.arity(3):
    spec.hasWith = true
    spec.withName = arg
    if spec.withName.kind != Ident or spec.withName.named("_"):
      return
        parseFail("expected a valid identifier for simdLoopWith name", spec.withName)
    skip arg
  else:
    return parseFail("expected a loop routine block", n)

  if arg.stmtKind != StmtsS:
    return parseFail("expected a routine block", arg)

  var c = default(NifCursor)
  var errMsg = ""
  var errAt = default(NifCursor)
  if not onlyStatementStrict(
    arg,
    {FuncS, ProcS},
    "expected one func or proc",
    "expected one func or proc",
    c,
    errMsg,
    errAt,
  ):
    return parseFail(errMsg, errAt)
  spec.routineKind = c.stmtKind
  let r = asRoutine(c)

  # Nimony lowers {.simdLoop.} leaving empty (pragmas) or DotToken.
  let emptyPragmas =
    r.pragmas.kind == DotToken or
    (r.pragmas.otherKind == PragmasU and r.pragmas.arity(0))
  if not emptyPragmas:
    return parseFail("additional routine pragmas are not supported", r.pragmas)
  if r.name.kind != Ident or r.name.named("_"):
    return parseFail("expected a named func or proc", r.name)
  if spec.hasWith:
    if spec.withName.identText == r.name.identText:
      return parseFail("simdLoopWith name must differ from routine name", spec.withName)
    elif sameStyleIdent(spec.withName.identText, r.name.identText):
      spec.addStyleCheck(
        scForbidIgnoreStyle, "simdLoopWith name must differ from routine name",
        spec.withName.info,
      )
  if r.typevars.kind != DotToken:
    return parseFail("generic routines are not supported", r.typevars)
  if r.pattern.kind != DotToken:
    return parseFail("term-rewriting patterns are not supported", r.pattern)
  if r.retType.kind != DotToken:
    return parseFail("expected a void routine with a mutable float32 span", r.retType)
  if r.effects.kind != DotToken:
    return parseFail("routine effect annotations are not supported", r.effects)
  if r.params.otherKind != ParamsU or not r.params.firstChild.hasMore:
    return parseFail("expected a void routine with a mutable float32 span", r.params)
  if r.body.stmtKind != StmtsS:
    return parseFail("expected a routine body", r.body)

  spec.name = r.name
  spec.exported = r.exported
  spec.paramsCursor = r.params
  spec.info = r.name.info

  var paramIndex = 0
  for p in r.params.children:
    let param = asLocal(p)
    if param.exported.kind != DotToken:
      return parseFail("parameters cannot be exported", param.exported)
    if param.name.kind != Ident or param.val.kind != DotToken or
        param.pragmas.kind != DotToken:
      return parseFail("expected plain parameters without defaults or pragmas", p)
    if param.typ.typeKind == VarargsT or param.typ.typeHead.named("varargs"):
      return parseFail("varargs parameters are not supported", p)
    let isDisc = param.name.named("_")
    if not isDisc:
      if spec.hasParamNamed(param.name.identText):
        return parseFail(
          "duplicate parameter name '" & param.name.identText & "'", param.name
        )
      elif spec.hasParamStyle(param.name.identText):
        spec.addStyleCheck(
          scForbidIgnoreStyle,
          "duplicate parameter name '" & param.name.identText & "'",
          param.name.info,
        )
      if spec.hasWith:
        if param.name.named(spec.withName.identText):
          return parseFail("parameter name cannot shadow simdLoopWith name", param.name)
        elif sameStyleIdent(param.name.identText, spec.withName.identText):
          spec.addStyleCheck(
            scForbidIgnoreStyle, "parameter name cannot shadow simdLoopWith name",
            param.name.info,
          )
        if param.name.named("exec"):
          return parseFail(
            "parameter name '" & param.name.identText &
              "' conflicts with simdLoopWith 'exec' parameter",
            param.name,
          )
        elif sameStyleIdent(param.name.identText, "exec"):
          spec.addStyleCheck(
            scForbidIgnoreStyle,
            "parameter name '" & param.name.identText &
              "' conflicts with simdLoopWith 'exec' parameter",
            param.name.info,
          )

    if paramIndex == 0:
      if isDisc:
        return parseFail("expected a named span", param.name)
      if param.typ.typeKind != MutT or not param.typ.arity(1) or
          not spec.isFloat32OpenArray(
            param.typ.firstChild, "first argument must be var openArray[float32]"
          ):
        return parseFail("first argument must be var openArray[float32]", param.typ)
      spec.params.add MapParam(
        role: prDst,
        name: param.name,
        typ: param.typ,
        node: p,
        info: p.info,
        isDiscard: false,
      )
    else:
      if spec.isFloat32OpenArray(
        param.typ, "expected float32 or openArray[float32] input"
      ):
        if isDisc:
          return parseFail("expected a named input span", param.name)
        spec.params.add MapParam(
          role: prInput,
          name: param.name,
          typ: param.typ,
          node: p,
          info: p.info,
          isDiscard: false,
        )
        inc spec.inputCount
      elif spec.isFloat32ScalarType(param.typ):
        spec.params.add MapParam(
          role: prScalar,
          name: param.name,
          typ: param.typ,
          node: p,
          info: p.info,
          isDiscard: isDisc,
        )
      elif param.typ.typeKind == MutT:
        return
          parseFail("only the first parameter may be var openArray[float32]", param.typ)
      else:
        return parseFail("expected float32 or openArray[float32] input", param.typ)
    inc paramIndex

  let dstName = spec.params[0].name.identText

  var loopNode = default(NifCursor)
  if not onlyStatementStrict(
    r.body,
    {ForS},
    "expected one for loop",
    "expected only one for loop",
    loopNode,
    errMsg,
    errAt,
  ):
    return parseFail(errMsg, errAt)

  let loop = asForStmt(loopNode)
  let it = loop.iter
  if it.exprKind != InfixX or not it.arity(3) or not it.firstChild.named("..<") or
      it.childAt(1).kind != IntLit or it.childAt(1).intValue != 0:
    return parseFail("expected range 0 ..< " & dstName & ".len", it)
  let last = it.childAt(2)
  if last.exprKind != DotX or not last.arity(2) or
      not spec.matchIdent(
        last.firstChild, dstName, "expected range 0 ..< " & dstName & ".len"
      ) or
      not spec.matchIdent(
        last.childAt(1), "len", "expected range 0 ..< " & dstName & ".len"
      ):
    return parseFail("expected range 0 ..< " & dstName & ".len", it)

  if loop.vars.otherKind != UnpackflatU or not loop.vars.arity(1) or
      loop.vars.firstChild.stmtKind != LetS:
    return parseFail("expected one loop index", loop.vars)
  let index = asLocal(loop.vars.firstChild)
  if index.exported.kind != DotToken:
    return parseFail("loop index cannot be exported", index.exported)
  if index.pragmas.kind != DotToken:
    return parseFail("loop index pragmas are not supported", index.pragmas)
  spec.indexName = index.name
  if spec.indexName.kind != Ident or spec.indexName.named("_"):
    return parseFail("expected a named loop index", spec.indexName)
  let idxName = spec.indexName.identText
  if spec.hasParamNamed(idxName):
    return parseFail("loop index cannot shadow a parameter", spec.indexName)
  elif spec.hasParamStyle(idxName):
    spec.addStyleCheck(
      scForbidIgnoreStyle, "loop index cannot shadow a parameter", spec.indexName.info
    )

  var asgnNode = default(NifCursor)
  if not onlyStatementStrict(
    loop.body,
    {AsgnS},
    "expected one assignment",
    "expected only one assignment",
    asgnNode,
    errMsg,
    errAt,
  ):
    return parseFail(errMsg, errAt)

  if not asgnNode.arity(2):
    return parseFail("expected one assignment", asgnNode)
  let lhs = asgnNode.firstChild
  if lhs.exprKind != AtX or not lhs.arity(2) or
      not spec.matchIdent(
        lhs.firstChild, dstName, "write only to " & dstName & "[" & idxName & "]"
      ) or
      not spec.matchIdent(
        lhs.childAt(1), idxName, "write only to " & dstName & "[" & idxName & "]"
      ):
    return parseFail("write only to " & dstName & "[" & idxName & "]", lhs)

  let rhs = asgnNode.childAt(1)
  spec.bodyInfo = rhs.info
  var seenSpans = newSeq[bool](spec.params.len)
  let rootIdx = parseExprNode(spec, rhs, idxName, seenSpans, errMsg, errAt)
  if rootIdx < 0:
    return parseFail(errMsg, errAt)
  spec.root = rootIdx

  MapParseResult(ok: true, spec: spec)
