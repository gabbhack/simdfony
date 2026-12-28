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
    if parts[i] != owner and parts[i].len > 0:
      result.add "." & parts[i]

proc read(r: var Reader, t: ExpandedToken, refs: var seq[string], track: bool): string =
  case t.tk
  of ParLe:
    let tag = r.decodeStr(t)
    result = "(" & tag
    var visible = track
    var index = 0
    var child = default(ExpandedToken)
    while true:
      r.next(child)
      if child.tk == ParRi:
        break
      # An unexported field is an implementation detail of its public owner.
      if tag == "fld" and index == 1 and child.tk == DotToken:
        visible = false
      result.add " " & read(r, child, refs, visible)
      inc index
    result.add ")"
  of Symbol, SymbolDef:
    let key = r.decodeStr(t)
    if track and t.tk == Symbol:
      refs.add key
    result = symbol(key, r.thisModule)
  of DotToken:
    result = "."
  of StrLit:
    result = "\"" & r.decodeStr(t).replace("\n", "\\n") & "\""
  of UnknownToken, EofToken:
    quit("malformed signature", 2)
  else:
    result = r.decodeStr(t)

proc read(r: var Reader, t: ExpandedToken): string =
  var unused: seq[string] = @[]
  read(r, t, unused, false)

proc privateTypes(prefix: string) =
  # A resolved alias can name a transitively imported module absent from the
  # caller's import list. Index defining modules before normalizing symbols.
  var hidden: seq[string] = @[]
  var dependencies: seq[tuple[key: string, refs: seq[string]]] = @[]
  for i in 3 .. paramCount():
    var r = nifreader.open(paramStr(i))
    var t = default(ExpandedToken)
    r.next(t)
    let internal = decodeFilename(t).startsWith(prefix)
    while true:
      r.next(t)
      if t.tk == EofToken:
        break
      if t.tk == UnknownToken:
        quit("malformed NIF", 2)
      if t.tk != ParLe or r.decodeStr(t) != "type":
        continue
      r.next(t)
      if t.tk != SymbolDef:
        continue
      let key = r.decodeStr(t)
      r.next(t) # export marker
      r.next(t) # type parameters or instantiated type and arguments
      if internal and not (t.tk == ParLe and r.decodeStr(t) == "at"):
        hidden.add key
        continue
      # Even a local type can expose public fields through an alias or return.
      var refs: seq[string] = @[]
      discard read(r, t, refs, true)
      r.next(t)
      discard read(r, t) # pragmas
      r.next(t)
      discard read(r, t, refs, true) # type body
      if refs.len > 0:
        dependencies.add (key: key, refs: refs)
    r.close()
  # Propagate through aliases, visible fields and generic instances.
  var i = 0
  while i < hidden.len:
    for dep in dependencies:
      if hidden[i] in dep.refs and dep.key notin hidden:
        hidden.add dep.key
    inc i
  for key in hidden:
    echo key

proc reExport(r: var Reader, owner, kind, root: string) =
  # The compiler stores absolute paths and emits filtered names in hash order.
  var tok = default(ExpandedToken)
  r.next(tok)
  if tok.tk != StrLit:
    quit("expected module path in " & kind, 2)
  let path = r.decodeStr(tok)
  if not path.startsWith(root):
    quit("untracked re-export: " & path, 2)
  var names: seq[string] = @[]
  while true:
    r.next(tok)
    if tok.tk == ParRi:
      break
    names.add read(r, tok)
  names.sort()
  var edge = owner & " (" & kind & " " & path[root.len .. ^1]
  for name in names:
    edge.add " " & name
  echo edge, ")"

proc visit(r: var Reader, owner, root: string, hidden: seq[string]) =
  var tok = default(ExpandedToken)
  while true:
    r.next(tok)
    case tok.tk
    of ParRi, EofToken:
      break
    of UnknownToken:
      quit("malformed NIF", 2)
    of ParLe:
      let kind = r.decodeStr(tok)
      let binding = kind in ["const", "let", "var", "glet", "gvar", "tlet", "tvar"]
      if kind in ["stmts", "index"]:
        visit(r, owner, root, hidden)
      elif kind in ["export", "fromexport", "exportexcept"]:
        reExport(r, owner, kind, root)
      elif binding or
          kind in [
            "func", "proc", "iterator", "template", "macro", "converter", "method",
            "type",
          ]:
        var fields: seq[string] = @[]
        var refs: seq[string] = @[]
        while true:
          r.next(tok)
          if tok.tk == ParRi:
            break
          let i = fields.len
          let surface =
            if binding:
              i == 3
            elif kind == "type":
              i in [2, 4]
            else:
              i in 3 .. 5
          fields.add read(r, tok, refs, surface and fields[1] == "x")
        let required =
          if binding:
            4
          elif kind == "type":
            5
          else:
            6
        if fields.len < required:
          quit("malformed " & kind & " in " & owner, 2)
        # Include every concept in a public module, even private bases several
        # levels deep. A public concept's own NIF only names its parents.
        let privateBase =
          kind == "type" and fields[4].startsWith("(concept ") and fields[1] != "x"
        if fields[1] != "x" and not privateBase:
          continue
        var signature = owner & "." & fields[0] & " " & kind
        if privateBase:
          signature.add " private"
        for key in refs:
          if key in hidden:
            signature.add " private-type " & key
            break
        if kind == "type":
          signature.add " " & fields[2] & " " & fields[4]
        elif binding:
          signature.add " " & fields[3]
        else:
          # type variables, parameters (including modes and defaults), result
          for i in 3 .. 5:
            signature.add " " & fields[i]
        echo signature.replace(
          "(or (u 8) (i 8) (u 16) (i 16) (u 32) (i 32) (u 64) (i 64) (f 32) (f 64))",
          "Lane{u8,i8,u16,i16,u32,i32,u64,i64,f32,f64}",
        )
      else:
        discard read(r, tok)
    else:
      discard

proc main() =
  if paramStr(1) == "--private-types":
    privateTypes(paramStr(2))
    return
  var hidden: seq[string] = @[]
  if paramCount() == 4:
    try:
      hidden = readFile(paramStr(4)).splitLines()
    except:
      quit("cannot read private type inventory", 2)
  var r = nifreader.open(paramStr(1))
  visit(r, paramStr(2), paramStr(3), hidden)
  r.close()

main()
