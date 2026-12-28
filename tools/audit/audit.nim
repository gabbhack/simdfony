## Snapshot operations worth review in unexpanded .nim input using the
## pinned compiler's NIF reader. The caller supplies file and display name.
import nifreader
import std/[cmdline, syncio, strutils]

func watched(word: string): bool =
  case word
  of "cast", "addr", "unsafeaddr", "pointer", "ptr", "uncheckedarray", "copymem",
      "movemem", "zeromem", "cmpmem", "alloc", "alloc0", "allocshared", "allocshared0",
      "realloc", "reallocshared", "dealloc", "deallocshared", "importc", "importcpp",
      "importjs", "emit", "asm", "instruction", "magic", "compile", "passc", "passl",
      "dynlib", "header", "codegendecl", "intrinsic", "noinit", "nodestroy", "assume",
      "boundschecks", "checks", "unchecked", "cstring", "overflowchecks", "rangechecks",
      "nilchecks", "floatchecks", "infchecks", "nanchecks", "plugin", "plugincall",
      "haddr", "uncheckedaccess", "uncheckedassign":
    true
  else:
    false

func auditWord(name: string, generator: bool): string =
  result = normalize(name)
  if not generator or watched(result):
    return
  # Match actual PIN/NEXT enum names from models/nimony_tags.nim. In
  # particular, compiles and plugins are not statement tags.
  case result
  of "uarray", "uarrayt", "uarraytagid":
    result = "uncheckedarray"
  of "addrx", "castx", "haddrx", "plugincallx", "emits", "assumes", "asms", "ptrt",
      "cstringt", "pointert", "plugincallt", "uncheckedu", "castp", "emitp", "magicp",
      "importcp", "importcppp", "dynlibp", "headerp", "nodestroyp", "pluginp",
      "noinitp", "assumep", "passlp", "passcp", "uncheckedaccessp", "uncheckedassignp",
      "compilep", "instructionp", "intrinsicp", "importjsp":
    result.setLen(result.len - 1)
  else:
    if result.endsWith("tagid"):
      result.setLen(result.len - 5)

proc readAll(path: string): string =
  try:
    result = readFile(path)
  except:
    quit("cannot read file: " & path, 2)

proc errLine(msg: string) =
  try:
    stderr.writeLine(msg)
  except:
    discard

proc checkBoundary(prefix, inventoryPath: string) =
  var bad = false
  for rawLine in readAll(inventoryPath).splitLines():
    let trimmed = rawLine.strip()
    if trimmed.len == 0:
      continue
    let separator = trimmed.find(' ')
    if separator < 0 or not trimmed[separator + 1 .. ^1].startsWith(prefix):
      errLine("out of trusted boundary: " & rawLine)
      bad = true
  if bad:
    quit(1)

proc quoted(r: var Reader): string =
  # Match Nimony's takeUnquoted: adjacent atoms form a single identifier.
  result = ""
  var t = default(ExpandedToken)
  while true:
    r.next(t)
    case t.tk
    of ParRi:
      break
    of EofToken, UnknownToken, ParLe:
      quit("Malformed quoted identifier", 2)
    of CharLit:
      result.add decodeChar(t)
    else:
      result.add r.decodeStr(t)

proc main() =
  if paramCount() == 3 and paramStr(1) == "--check-boundary":
    checkBoundary(paramStr(2), paramStr(3))
    return
  if paramCount() != 2:
    quit("expected input.nif and label", 2)
  let label = paramStr(2)
  let generator = "/simdfony/private/plugin/" in label
  let loops = label == "src/simdfony/loops.nim"
  var r = nifreader.open(paramStr(1))
  var token = default(ExpandedToken)
  var parents: seq[string] = @[]
  var templateName = ""
  var pluginTemplates: seq[string] = @[]
  while true:
    r.next(token)
    var name = ""
    case token.tk
    of EofToken:
      break
    of UnknownToken:
      quit("Malformed NIF", 2)
    of ParRi:
      if parents.len == 0:
        quit("Malformed NIF", 2)
      parents.setLen(parents.len - 1)
      continue
    of ParLe:
      name = r.decodeStr(token)
      if name == "quoted":
        name = quoted(r)
      else:
        parents.add name
        if name == "template":
          templateName = ""
    of Ident:
      name = r.decodeStr(token)
      if parents.len > 0 and parents[^1] == "template" and templateName.len == 0:
        templateName = name
    of StrLit:
      # Plugin builders accept raw NIF trees as well as qualified names.
      if not generator:
        continue
      for part in r.decodeStr(token).split(AllChars - IdentChars):
        if part.len == 0:
          continue
        let word = auditWord(part, generator)
        if watched(word):
          echo label, " ", word
      continue
    else:
      continue
    let word = auditWord(name, generator)
    if word == "plugin":
      if "import" in parents and parents[^1] == "infix":
        continue # private/plugin/...
      # Only the two public loop templates may invoke the reviewed generator.
      if loops and templateName in ["simdLoop", "simdLoopWith"] and
          templateName notin pluginTemplates and
          parents == @["stmts", "template", "pragmas", "kv"]:
        r.next(token)
        if token.tk != StrLit:
          quit("Unexpected plugin target in " & label, 1)
        if r.decodeStr(token) == "private/plugin/expandloops":
          pluginTemplates.add templateName
          continue
    if watched(word):
      echo label, " ", word
  if parents.len != 0:
    quit("Malformed NIF", 2)
  r.close()

main()
