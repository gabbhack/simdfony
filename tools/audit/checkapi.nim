## V2 public API policy checker for `tools/api.sh` (replaces AWK policy script).
## Enforces:
## 1. Zero private re-exports (`simdfony/private/...`) from any public module.
## 2. Root `simdfony` re-exports ONLY `simdfony/{execution,bytes,f32}.nim`.
## 3. Every required pure `func` in committed `tools/audit/api_purity.txt` stays a `func`.
## 4. Zero `func` -> `proc` weakenings and zero unexpected public `proc` declarations.
import std/[algorithm, cmdline, syncio, strutils]

func overloadKey(tokens: seq[string]): string =
  result = tokens[0]
  var depth = 0
  var inParams = false
  for i in 2 ..< tokens.len:
    let tok = tokens[i]
    if tok.startsWith("(params"):
      inParams = true
    if tokens[i - 1] != "(param":
      result.add " "
      result.add tok
    for c in tok:
      if c == '(': inc depth
      elif c == ')': dec depth
    if inParams and depth == 0:
      break

func containsStr(xs: seq[string]; s: string): bool =
  for x in xs:
    if x == s: return true
  false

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

proc main() =
  if paramCount() != 2:
    errLine("usage: checkapi <api_purity.txt> <sigs_file>")
    quit(2)

  let purityContent = readAll(paramStr(1))
  var requiredFuncs: seq[string] = @[]
  for rawLine in purityContent.splitLines():
    let line = rawLine.strip()
    if line.len == 0 or line[0] == '#': continue
    let toks = line.splitWhitespace()
    if toks.len > 0 and not containsStr(requiredFuncs, toks[0]):
      requiredFuncs.add toks[0]
  requiredFuncs.sort()

  let sigsContent = readAll(paramStr(2))
  var seenFuncs: seq[string] = @[]
  var failed = false

  for rawLine in sigsContent.splitLines():
    let line = rawLine.strip()
    if line.len == 0: continue
    let toks = line.splitWhitespace()
    if toks.len < 2: continue
    let sym = toks[0]
    let kind = toks[1]

    if kind == "func":
      if not containsStr(seenFuncs, sym):
        seenFuncs.add sym
    elif kind == "proc":
      if containsStr(requiredFuncs, sym):
        errLine("FAIL: func->proc weakening against api_purity.txt: " & overloadKey(toks))
      else:
        errLine("FAIL: unexpected public proc (func->proc weakening): " & overloadKey(toks))
      failed = true
    elif kind == "(export" or kind == "(fromexport" or kind == "(exportexcept":
      if toks.len >= 3:
        let rawTarget = toks[2]
        if rawTarget.startsWith("simdfony/private/"):
          errLine("Unexpected private re-export: " & line)
          failed = true
        if sym == "simdfony":
          var target = rawTarget
          if target.endsWith(")"):
            target = target[0 .. ^2]
          if target != "simdfony/execution.nim" and
             target != "simdfony/bytes.nim" and
             target != "simdfony/f32.nim":
            errLine("Unexpected root simdfony re-export: " & line)
            failed = true

  for req in requiredFuncs:
    if not containsStr(seenFuncs, req):
      errLine("FAIL: missing required pure func from api_purity.txt: " & req)
      failed = true

  if failed:
    quit(1)

main()
