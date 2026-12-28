## Pure-Nimony ELF / disassembly / QEMU-range verification helper for Simdfony tooling.
## Replaces awk/gawk/mawk across tools/{codegen,scalable,predicates}.sh.
## Must compile cleanly on both PIN and NEXT with `nimony n -d:release`.
import std/[cmdline, syncio, strutils]

proc isHexDigit(c: char): bool {.inline.} =
  (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f') or (c >= 'A' and c <= 'F')

proc hexVal(c: char): uint64 {.inline.} =
  if c >= '0' and c <= '9':
    uint64(ord(c) - ord('0'))
  elif c >= 'a' and c <= 'f':
    uint64(ord(c) - ord('a') + 10)
  else:
    uint64(ord(c) - ord('A') + 10)

proc isAllHex(s: string): bool =
  if s.len == 0:
    return false
  for c in s:
    if not isHexDigit(c):
      return false
  true

proc parseHexU64(s: string, ok: var bool): uint64 =
  var start = 0
  if s.len >= 2 and s[0] == '0' and (s[1] == 'x' or s[1] == 'X'):
    start = 2
  if start >= s.len:
    ok = false
    return 0'u64
  var acc = 0'u64
  for i in start ..< s.len:
    let c = s[i]
    if not isHexDigit(c):
      ok = false
      return 0'u64
    acc = (acc shl 4) or hexVal(c)
  ok = true
  acc

proc toLowerHex(v: uint64): string =
  if v == 0'u64:
    return "0"
  const digits = "0123456789abcdef"
  var tmp = ""
  var x = v
  while x > 0'u64:
    tmp.add(digits[int(x and 15'u64)])
    x = x shr 4
  result = newString(tmp.len)
  for i in 0 ..< tmp.len:
    result[i] = tmp[tmp.len - 1 - i]

proc normalizeHexStr(s: string, ok: var bool): string =
  let v = parseHexU64(s, ok)
  if ok:
    toLowerHex(v)
  else:
    ""

proc parseDecInt(s: string, ok: var bool): int =
  if s.len == 0:
    ok = false
    return 0
  var acc = 0
  for c in s:
    if c < '0' or c > '9':
      ok = false
      return 0
    acc = acc * 10 + (ord(c) - ord('0'))
  ok = true
  acc

proc unescapeLiteralDot(s: string): string =
  result = ""
  var i = 0
  while i < s.len:
    if i + 2 < s.len and s[i] == '[' and s[i + 1] == '.' and s[i + 2] == ']':
      result.add('.')
      i += 3
    else:
      result.add(s[i])
      inc i

proc matchesPattern(name, pattern: string): bool =
  if pattern == "*" or pattern == ".*":
    return true
  for rawAlt in pattern.split('|'):
    if rawAlt.len == 0:
      continue
    let alt = unescapeLiteralDot(rawAlt)
    if alt[0] == '^':
      let pref = alt[1 .. ^1]
      if name.startsWith(pref):
        return true
    else:
      if alt in name:
        return true
  false

proc isBranchMnemonic(tok: string): bool =
  if tok == "call" or tok == "jmp":
    return true
  if tok.len >= 2 and tok[0] == 'j':
    for i in 1 ..< tok.len:
      let c = tok[i]
      if c < 'a' or c > 'z':
        return false
    return true
  false

proc loadText(path: string): string =
  try:
    result = readFile(path)
  except:
    quit("Failed to read file: " & path, 2)

proc cmdNmText(nmFile: string) =
  let content = loadText(nmFile)
  for line in content.splitLines():
    let f = line.splitWhitespace()
    if f.len == 4 and (f[2] == "t" or f[2] == "T"):
      echo f[0], " ", f[1], " ", f[3]

proc cmdSymMatch(symFile, pattern, mode: string) =
  let content = loadText(symFile)
  var allRows: seq[string] = @[]
  var exactRows: seq[string] = @[]
  for line in content.splitLines():
    let f = line.splitWhitespace()
    if f.len < 3:
      continue
    let name = f[2]
    if matchesPattern(name, pattern):
      if mode == "--addrs":
        echo f[0]
      elif mode == "--first-nonclone":
        let row = f[0] & " " & f[1] & " " & name
        allRows.add(row)
        if not (".constprop." in name or ".isra." in name or name.endsWith(".cold")):
          exactRows.add(row)
      else:
        echo f[0], " ", f[1], " ", name
  if mode == "--first-nonclone":
    if exactRows.len > 0:
      echo exactRows[0]
    elif allRows.len > 0:
      echo allRows[0]

proc cmdBranchTargets(asmFile: string) =
  let content = loadText(asmFile)
  var seen: seq[string] = @[]
  for line in content.splitLines():
    if not ('<' in line and '>' in line):
      continue
    let f = line.splitWhitespace()
    var i = 0
    while i + 1 < f.len:
      if isBranchMnemonic(f[i]) and isAllHex(f[i + 1]):
        var ok = false
        let norm = normalizeHexStr(f[i + 1], ok)
        if ok:
          var dup = false
          for s in seen:
            if s == norm:
              dup = true
              break
          if not dup:
            seen.add(norm)
            echo norm
        break
      inc i

proc isVfmaddPs(tok: string): bool =
  if not tok.startsWith("vfmadd") or not tok.endsWith("ps"):
    return false
  if tok.len <= 8:
    return false
  for i in 6 ..< tok.len - 2:
    if tok[i] < '0' or tok[i] > '9':
      return false
  true

proc cmdDotAccum(asmFile, reg: string) =
  let content = loadText(asmFile)
  var labels: seq[string] = @[]
  var labelLines: seq[int] = @[]
  var mulLine = 0
  var addLine = 0
  var fusedLine = 0
  var lineNo = 0
  for line in content.splitLines():
    inc lineNo
    let f = line.splitWhitespace()
    if f.len < 2:
      continue
    if f[0].endsWith(":"):
      let hexPart = f[0][0 .. ^2]
      if isAllHex(hexPart):
        labels.add(f[0])
        labelLines.add(lineNo)
    let op = f[1]
    let ops =
      if f.len >= 3:
        f[2]
      else:
        ""
    if op == "vmulps" and (reg in ops):
      mulLine = lineNo
    if op == "vaddps" and (reg in ops):
      addLine = lineNo
    if isVfmaddPs(op) and (reg in ops):
      fusedLine = lineNo
    if op.len >= 2 and op[0] == 'j' and ops.len > 0:
      let targetLabel = ops & ":"
      var startLine = 0
      for idx in 0 ..< labels.len:
        if labels[idx] == targetLabel:
          startLine = labelLines[idx]
          break
      # A shorter control loop may precede the vectorized accumulation.
      if startLine > 0 and
          (fusedLine >= startLine or (mulLine >= startLine and addLine >= startLine)):
        return
  quit("Missing " & reg & " dot accumulation in " & asmFile, 1)

proc cmdTextRange(objdumpHFile: string) =
  let content = loadText(objdumpHFile)
  for line in content.splitLines():
    let f = line.splitWhitespace()
    if f.len >= 4 and f[1] == ".text":
      var okSz = false
      var okVa = false
      let sz = parseHexU64(f[2], okSz)
      let va = parseHexU64(f[3], okVa)
      if okSz and okVa:
        echo "0x", toLowerHex(va), "..0x", toLowerHex(va + sz)
        return
  quit("Could not locate .text section in " & objdumpHFile, 1)

proc isMax128SimdfonySym(name: string): bool =
  const prefixes = [
    "cgMax128", "cgFindMax128_", "cgScanUntilMax128_", "cgAxpyMax128_",
    "cgDotFastMax128_", "findByte", "scanUntil", "axpy", "dotFast", "sf_",
  ]
  for p in prefixes:
    if name.startsWith(p):
      return true
  false

proc cmdSfRanges(nmFile: string) =
  let content = loadText(nmFile)
  var outStr = ""
  for line in content.splitLines():
    let f = line.splitWhitespace()
    if f.len == 4 and (f[2] == "t" or f[2] == "T") and isMax128SimdfonySym(f[3]):
      var okLo = false
      var okSz = false
      let lo = parseHexU64(f[0], okLo)
      let sz = parseHexU64(f[1], okSz)
      if okLo and okSz and sz > 0'u64:
        if outStr.len > 0:
          outStr.add(',')
        outStr.add("0x")
        outStr.add(toLowerHex(lo))
        outStr.add("..0x")
        outStr.add(toLowerHex(lo + sz))
  if outStr.len == 0:
    quit("No Simdfony symbol ranges found in " & nmFile, 1)
  echo outStr

proc cmdObjdumpSyms(symFile, pattern: string) =
  # Parses `llvm-objdump -t` lines: <addr> <flags...> F .text <size> <name>
  let content = loadText(symFile)
  for line in content.splitLines():
    let f = line.splitWhitespace()
    if f.len >= 6 and f[2] == "F" and f[3] == ".text":
      let name = f[f.len - 1]
      if matchesPattern(name, pattern):
        echo f[0], " ", f[4], " ", name

proc cmdTraceSyms(symFile, traceFile: string) =
  # Resolves PIE-normalized runtime hex addresses in traceFile against nm-text symFile.
  # Prints unique executed "<addr> <size> <name>" lines; fails if traceFile has 0 resolved symbols.
  let symContent = loadText(symFile)
  var symAddrs: seq[uint64] = @[]
  var symLines: seq[string] = @[]
  for line in symContent.splitLines():
    let f = line.splitWhitespace()
    if f.len < 3:
      continue
    var ok = false
    let a = parseHexU64(f[0], ok)
    if ok:
      symAddrs.add(a)
      symLines.add(f[0] & " " & f[1] & " " & f[2])

  let traceContent = loadText(traceFile)
  var seen: seq[uint64] = @[]
  var resolved = 0
  for rawLine in traceContent.splitLines():
    let line = rawLine.strip()
    if line.len == 0:
      continue
    var ok = false
    let a = parseHexU64(line, ok)
    if not ok:
      continue
    var dup = false
    for s in seen:
      if s == a:
        dup = true
        break
    if dup:
      continue
    for i in 0 ..< symAddrs.len:
      if symAddrs[i] == a:
        seen.add(a)
        echo symLines[i]
        inc resolved
        break
  if resolved == 0:
    quit("No executed symbols resolved from trace file: " & traceFile, 1)

proc cmdFilterElf(asmFile, expectCountStr, expectOpsCsv: string) =
  var okN = false
  let expectN = parseDecInt(expectCountStr, okN)
  if not okN:
    quit("Invalid expected_count: " & expectCountStr, 2)

  let content = loadText(asmFile)
  var fn = ""
  var hasCompress = false
  var hasCmp = false
  var hasPopcnt = false
  var foundCount = 0
  var foundList = ""
  var bad = false

  template flushFn() =
    if fn.len > 0 and hasCompress:
      inc foundCount
      if foundList.len > 0:
        foundList.add(',')
      foundList.add(fn)
      if not hasCmp or not hasPopcnt:
        stderr.writeLine(
          "FAIL: " & fn & " has vpcompressb but missing cmp/popcnt (cmp=" &
            (if hasCmp: "1" else: "0") & " popcnt=" & (if hasPopcnt: "1" else: "0") & ")"
        )
        bad = true
    hasCompress = false
    hasCmp = false
    hasPopcnt = false

  for line in content.splitLines():
    let f = line.splitWhitespace()
    if f.len >= 2 and isAllHex(f[0]) and f[1].startsWith("<") and f[1].endsWith(">:"):
      flushFn()
      fn = f[1][1 .. ^3]
      continue
    if f.len >= 2:
      let op = f[1]
      if op == "vpcompressb" and f.len >= 3 and f[2].startsWith("zmm"):
        hasCompress = true
      if (op.startsWith("vpcmp") or op.startsWith("vptest")) and ("zmm" in line):
        hasCmp = true
      if op == "popcnt":
        hasPopcnt = true
  flushFn()

  if foundCount != expectN:
    stderr.writeLine(
      "FAIL: expected " & $expectN & " hardware filter bodies, got " & $foundCount & " (" &
        foundList & ")"
    )
    quit(1)

  if expectOpsCsv.len > 0:
    for op in expectOpsCsv.split(','):
      if op.len > 0 and not (op in foundList):
        stderr.writeLine(
          "FAIL: expected op " & op & " in hardware filter bodies (" & foundList & ")"
        )
        quit(1)

  if bad:
    quit(1)
  echo "ELF OK: ", foundCount, " hardware filter bodies [", foundList, "]"

proc main() =
  if paramCount() < 1:
    quit(
      "Usage: checkcodegen <nm-text|sym-match|branch-targets|dot-accum|text-range|sf-ranges|objdump-syms|trace-syms|filter-elf> ...",
      2,
    )
  let cmd = paramStr(1)
  case cmd
  of "nm-text":
    if paramCount() != 2:
      quit("Usage: checkcodegen nm-text <nm_file>", 2)
    cmdNmText(paramStr(2))
  of "sym-match":
    if paramCount() < 3 or paramCount() > 4:
      quit(
        "Usage: checkcodegen sym-match <sym_file> <pattern> [--addrs|--first-nonclone]",
        2,
      )
    let mode =
      if paramCount() == 4:
        paramStr(4)
      else:
        ""
    cmdSymMatch(paramStr(2), paramStr(3), mode)
  of "branch-targets":
    if paramCount() != 2:
      quit("Usage: checkcodegen branch-targets <asm_file>", 2)
    cmdBranchTargets(paramStr(2))
  of "dot-accum":
    if paramCount() != 3:
      quit("Usage: checkcodegen dot-accum <asm_file> <reg>", 2)
    cmdDotAccum(paramStr(2), paramStr(3))
  of "text-range":
    if paramCount() != 2:
      quit("Usage: checkcodegen text-range <objdump_h_file>", 2)
    cmdTextRange(paramStr(2))
  of "sf-ranges":
    if paramCount() != 2:
      quit("Usage: checkcodegen sf-ranges <nm_file>", 2)
    cmdSfRanges(paramStr(2))
  of "objdump-syms":
    if paramCount() != 3:
      quit("Usage: checkcodegen objdump-syms <sym_file> <pattern>", 2)
    cmdObjdumpSyms(paramStr(2), paramStr(3))
  of "trace-syms":
    if paramCount() != 3:
      quit("Usage: checkcodegen trace-syms <sym_file> <trace_file>", 2)
    cmdTraceSyms(paramStr(2), paramStr(3))
  of "filter-elf":
    if paramCount() != 4:
      quit(
        "Usage: checkcodegen filter-elf <asm_file> <expected_count> <expected_ops_csv>",
        2,
      )
    cmdFilterElf(paramStr(2), paramStr(3), paramStr(4))
  else:
    quit("Unknown subcommand: " & cmd, 2)

main()
