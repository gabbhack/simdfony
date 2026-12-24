## Structural checks shared by the two untyped loop plugins.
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

proc parameter(params: NifCursor; name: string): bool =
  for p in params.children:
    if asLocal(p).name.named(name): return true
  false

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
