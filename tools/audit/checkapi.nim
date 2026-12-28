## V2 public API policy checker for `tools/api.sh` (replaces AWK policy script).
## Enforces:
## 1. Zero private re-exports (`simdfony/private/...`) from any public module.
## 2. Root `simdfony` re-exports ONLY `simdfony/{execution,bytes,f32}.nim`.
## 3. Every required pure overload in `tools/audit/api_purity.txt` keeps its signature.
## 4. Zero `func` -> `proc` weakenings and zero unexpected public `proc` declarations.
## 5. No private types in exported signatures or mutable global bindings.
import std/[algorithm, cmdline, syncio, strutils]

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
    if line.len == 0 or line[0] == '#':
      continue
    requiredFuncs.add line
  requiredFuncs.sort()

  let sigsContent = readAll(paramStr(2))
  var seenFuncs: seq[string] = @[]
  var failed = false

  for rawLine in sigsContent.splitLines():
    let line = rawLine.strip()
    if line.len == 0:
      continue
    let toks = line.splitWhitespace()
    if toks.len < 2:
      continue
    let sym = toks[0]
    let kind = toks[1]

    if toks.len > 2 and toks[2] == "private-type":
      errLine("FAIL: private type in public signature: " & line)
      failed = true
    if kind in ["var", "gvar", "tvar"]:
      errLine("FAIL: unexpected public mutable binding: " & line)
      failed = true

    if kind == "func":
      seenFuncs.add line
      seenFuncs.add sym # Legacy name-only V2_API_PURITY overrides.
    elif kind == "proc":
      if sym in requiredFuncs or line.replace(" proc ", " func ") in requiredFuncs:
        errLine("FAIL: func->proc weakening against api_purity.txt: " & line)
      else:
        errLine("FAIL: unexpected public proc (func->proc weakening): " & line)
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
          if target != "simdfony/execution.nim" and target != "simdfony/bytes.nim" and
              target != "simdfony/f32.nim":
            errLine("Unexpected root simdfony re-export: " & line)
            failed = true

  for req in requiredFuncs:
    if req notin seenFuncs:
      errLine("FAIL: missing required pure func from api_purity.txt: " & req)
      failed = true

  if failed:
    quit(1)

main()
