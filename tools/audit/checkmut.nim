## Disassembly checker for `tools/mutations.sh` (replaces AWK blocks for mutants #8b and #14).
## Modes:
##   checkmut vbmi2-ge <objdump.s>       -- verifies `sf_keep_ge` uses >= (not >) AVX-512BW compare
##   checkmut avx2-dot-loop <objdump.s>  -- verifies `sf_dot_avx2` performs ymm mul+add inside hot loop
import std/[cmdline, syncio, strutils]

func isHexStr(s: string): bool =
  if s.len == 0:
    return false
  for c in s:
    if c notin {'0' .. '9', 'a' .. 'f', 'A' .. 'F'}:
      return false
  true

func parseFuncHeader(line: string): string =
  let sp = line.find(' ')
  if sp <= 0 or not isHexStr(line[0 ..< sp]):
    return ""
  var i = sp
  while i < line.len and (line[i] == ' ' or line[i] == '\t'):
    inc i
  if i >= line.len or line[i] != '<':
    return ""
  let closeIdx = line.find(">:", i + 1)
  if closeIdx <= i + 1:
    return ""
  line[i + 1 ..< closeIdx]

func matchesFunc(name, target: string): bool =
  name == target or name.startsWith(target & ".")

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

proc checkVbmi2Ge(asmPath: string) =
  let content = readAll(asmPath)
  var inFn = false
  var found = false
  var geOk = false
  var gtBad = false

  for line in content.splitLines():
    let hdr = parseFuncHeader(line)
    if hdr.len > 0:
      if matchesFunc(hdr, "sf_keep_ge"):
        inFn = true
        found = true
      else:
        inFn = false
      continue
    if not inFn:
      continue
    let toks = line.strip().splitWhitespace()
    if toks.len < 3:
      continue
    let mnem = toks[1]
    let ops = toks[2]
    if "zmm" notin ops:
      continue
    if mnem == "vpcmpnltub" or mnem == "vpcmpleub":
      geOk = true
    elif mnem == "vpcmpub" and (
      ops.endsWith(",5") or ops.endsWith(",0x5") or ops.endsWith(",2") or
      ops.endsWith(",0x2")
    ):
      geOk = true
    elif mnem == "vpcmpnleub" or mnem == "vpcmpltub":
      gtBad = true

  if not found:
    echo "Missing sf_keep_ge symbol"
    quit(1)
  if gtBad or not geOk:
    echo "Wrong VBMI2 byteGe predicate in sf_keep_ge"
    quit(1)
  echo "VBMI2 sf_keep_ge predicate ok"

proc checkAvx2DotLoop(asmPath: string) =
  let content = readAll(asmPath)
  var inFn = false
  var found = false
  var ok = false
  var lineNo = 0
  var mulLine = -1
  var addLine = -1
  var fusedLine = -1
  var addrKeys: seq[string] = @[]
  var addrLines: seq[int] = @[]

  for line in content.splitLines():
    inc lineNo
    let hdr = parseFuncHeader(line)
    if hdr.len > 0:
      if matchesFunc(hdr, "sf_dot_avx2"):
        inFn = true
        found = true
        mulLine = -1
        addLine = -1
        fusedLine = -1
        addrKeys = @[]
        addrLines = @[]
      else:
        inFn = false
      continue
    if not inFn:
      continue
    let toks = line.strip().splitWhitespace()
    if toks.len < 2:
      continue
    if toks[0].endsWith(":"):
      let a = toks[0][0 .. ^2]
      if isHexStr(a):
        addrKeys.add a
        addrLines.add lineNo
    let mnem = toks[1]
    let ops =
      if toks.len >= 3:
        toks[2]
      else:
        ""
    if "ymm" in ops:
      if mnem == "vmulps":
        mulLine = lineNo
      elif mnem == "vaddps":
        addLine = lineNo
      elif mnem.startsWith("vfmadd") and mnem.endsWith("ps"):
        fusedLine = lineNo
    if mnem.len >= 2 and mnem[0] == 'j' and toks.len >= 3:
      let targetAddr = toks[2]
      for i in 0 ..< addrKeys.len:
        if addrKeys[i] == targetAddr:
          let startLine = addrLines[i]
          if fusedLine >= startLine or (mulLine >= startLine and addLine >= startLine):
            ok = true
          break

  if not found:
    echo "Missing sf_dot_avx2 symbol"
    quit(1)
  if not ok:
    echo "False vectorization: missing ymm multiply-add inside sf_dot_avx2 loop"
    quit(1)
  echo "AVX2 dot hot-loop vectorization ok"

proc main() =
  if paramCount() != 2:
    errLine("usage: checkmut <vbmi2-ge|avx2-dot-loop> <objdump.s>")
    quit(2)
  case paramStr(1)
  of "vbmi2-ge":
    checkVbmi2Ge(paramStr(2))
  of "avx2-dot-loop":
    checkAvx2DotLoop(paramStr(2))
  else:
    errLine("unknown checkmut mode: " & paramStr(1))
    quit(2)

main()
