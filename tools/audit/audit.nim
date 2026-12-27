## Snapshot operations worth review in unexpanded .nim input using the
## pinned compiler's NIF reader. The caller supplies file and display name.
import nifreader
import std/[cmdline, syncio, strutils]

func watched(word: string): bool =
  case word
  of "cast", "addr", "unsafeaddr", "pointer", "ptr", "uncheckedarray",
     "copymem", "movemem", "zeromem", "cmpmem", "alloc", "alloc0", "allocshared", "allocshared0",
     "realloc", "reallocshared", "dealloc", "deallocshared",
     "importc", "importcpp", "importjs", "emit", "asm", "instruction", "magic",
     "compile", "passc", "passl", "dynlib", "header", "codegendecl",
     "intrinsic", "noinit", "nodestroy", "assume", "boundschecks", "checks", "unchecked", "cstring": true
  else: false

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
    if trimmed.len == 0: continue
    let toks = trimmed.splitWhitespace()
    if toks.len < 2 or not toks[1].startsWith(prefix):
      errLine("out of trusted boundary: " & rawLine)
      bad = true
  if bad:
    quit(1)

proc main() =
  if paramCount() == 3 and paramStr(1) == "--check-boundary":
    checkBoundary(paramStr(2), paramStr(3))
    return
  if paramCount() != 2: quit("expected input.nif and label", 2)
  let label = paramStr(2)
  var r = nifreader.open(paramStr(1))
  var token = default(ExpandedToken)
  while true:
    r.next(token)
    case token.tk
    of EofToken: break
    of UnknownToken: quit("Malformed NIF", 2)
    of ParLe, Ident:
      # Deliberately conservative: fold even initial case as well as underscores.
      let word = normalize(r.decodeStr(token))
      if watched(word): echo label, " ", word
    else: discard
  r.close()

main()
