## Produce a reviewable signature inventory, not a serialization of bodies.
## Nimony lowers exports away; use the parsed tree for those edges only.
import nifreader
import std/[cmdline, syncio, strutils]

func symbol(s: string): string =
  # Strip local disambiguators and module IDs but retain concrete generic
  # instantiation keys (e.g. openArray[byte] versus openArray[float32]).
  let parts = s.split('.')
  result = parts[0]
  if parts.len >= 4: result.add "." & parts[2]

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
  of Symbol, SymbolDef: result = symbol(r.decodeStr(t))
  of DotToken: result = "."
  of StrLit: result = "\"" & r.decodeStr(t).replace("\n", "\\n") & "\""
  of UnknownToken, EofToken: quit("malformed signature", 2)
  else: result = r.decodeStr(t)

proc visit(r: var Reader; owner: string; parsed: bool) =
  var tok = default(ExpandedToken)
  while true:
    r.next(tok)
    case tok.tk
    of ParRi, EofToken: break
    of UnknownToken: quit("malformed NIF", 2)
    of ParLe:
      let kind = r.decodeStr(tok)
      if kind == "stmts":
        visit(r, owner, parsed)
      elif parsed:
        let tree = read(r, tok)
        if kind == "export": echo owner, " ", tree
      elif kind in ["func", "proc", "iterator", "template", "macro", "converter", "method",
                    "type", "let", "var", "const"]:
        var fields: seq[string] = @[]
        while true:
          r.next(tok)
          if tok.tk == ParRi: break
          fields.add read(r, tok)
        if fields.len < 2 or fields[1] != "x": continue
        if owner == "selection" and fields[0] notin ["SimdLevel", "detectSimd", "supported"]: continue
        var signature = owner & "." & fields[0] & " " & kind
        if kind == "type":
          signature.add " " & fields[2] & " " & fields[4]
        elif kind in ["const", "let", "var"]:
          signature.add " " & fields[3]
        else:
          # type variables, parameters (including modes and defaults), result
          for i in 3 .. 5: signature.add " " & fields[i]
        echo signature.replace("(or (u 8) (i 8) (u 16) (i 16) (u 32) (i 32) (u 64) (i 64) (f 32) (f 64))", "Lane{u8,i8,u16,i16,u32,i32,u64,i64,f32,f64}")
      else: discard read(r, tok)
    else: discard

proc main() =
  var r = nifreader.open(paramStr(1))
  visit(r, paramStr(2), paramStr(3) == "parsed")
  r.close()
main()
