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

proc main() =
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
