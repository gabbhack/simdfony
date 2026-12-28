## Produce a reviewable signature inventory, not a serialization of bodies.
## Declarations come from semantic NIF, resolved re-exports from its index.
import nifreader
import std/[algorithm, cmdline, syncio, strutils]

func symbol(s, owner: string): string =
  # Ignore local disambiguators and the implicit owner of this declaration.
  # Both foreign module IDs and concrete generic keys distinguish overloads.
  let parts = s.split('.')
  result = parts[0]
  for i in 2 ..< parts.len:
    if parts[i] != owner and parts[i].len > 0: result.add "." & parts[i]

proc read(r: var Reader; t: ExpandedToken): string =
  case t.tk
  of ParLe:
    result = "(" & r.decodeStr(t)
    var child = default(ExpandedToken)
    while true:
      r.next(child)
      if child.tk == ParRi: break
      result.add " " & read(r, child)
    result.add ")"
  of Symbol, SymbolDef: result = symbol(r.decodeStr(t), r.thisModule)
  of DotToken: result = "."
  of StrLit: result = "\"" & r.decodeStr(t).replace("\n", "\\n") & "\""
  of UnknownToken, EofToken: quit("malformed signature", 2)
  else: result = r.decodeStr(t)

proc reExport(r: var Reader; owner, kind, root: string) =
  # The compiler stores absolute paths and emits filtered names in hash order.
  var tok = default(ExpandedToken)
  r.next(tok)
  if tok.tk != StrLit: quit("expected module path in " & kind, 2)
  let path = r.decodeStr(tok)
  if not path.startsWith(root): quit("untracked re-export: " & path, 2)
  var names: seq[string] = @[]
  while true:
    r.next(tok)
    if tok.tk == ParRi: break
    names.add read(r, tok)
  names.sort()
  var edge = owner & " (" & kind & " " & path[root.len .. ^1]
  for name in names: edge.add " " & name
  echo edge, ")"

proc visit(r: var Reader; owner, root: string) =
  var tok = default(ExpandedToken)
  while true:
    r.next(tok)
    case tok.tk
    of ParRi, EofToken: break
    of UnknownToken: quit("malformed NIF", 2)
    of ParLe:
      let kind = r.decodeStr(tok)
      let binding = kind in ["const", "let", "var", "glet", "gvar", "tlet", "tvar"]
      if kind in ["stmts", "index"]:
        visit(r, owner, root)
      elif kind in ["export", "fromexport", "exportexcept"]:
        reExport(r, owner, kind, root)
      elif binding or kind in ["func", "proc", "iterator", "template", "macro", "converter", "method", "type"]:
        var fields: seq[string] = @[]
        while true:
          r.next(tok)
          if tok.tk == ParRi: break
          fields.add read(r, tok)
        let required = if binding: 4 elif kind == "type": 5 else: 6
        if fields.len < required: quit("malformed " & kind & " in " & owner, 2)
        # Include every concept in a public module, even private bases several
        # levels deep. A public concept's own NIF only names its parents.
        let privateBase = kind == "type" and fields[4].startsWith("(concept ") and fields[1] != "x"
        if fields[1] != "x" and not privateBase: continue
        if owner == "selection" and fields[0] notin ["SimdLevel", "detectSimd", "supported"]: continue
        var signature = owner & "." & fields[0] & " " & kind
        if privateBase: signature.add " private"
        if kind == "type":
          signature.add " " & fields[2] & " " & fields[4]
        elif binding:
          signature.add " " & fields[3]
        else:
          # type variables, parameters (including modes and defaults), result
          for i in 3 .. 5: signature.add " " & fields[i]
        echo signature.replace("(or (u 8) (i 8) (u 16) (i 16) (u 32) (i 32) (u 64) (i 64) (f 32) (f 64))", "Lane{u8,i8,u16,i16,u32,i32,u64,i64,f32,f64}")
      else: discard read(r, tok)
    else: discard

proc main() =
  var r = nifreader.open(paramStr(1))
  visit(r, paramStr(2), paramStr(3))
  r.close()
main()
