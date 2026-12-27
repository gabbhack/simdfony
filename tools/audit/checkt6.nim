## Nimony verifier for T6a and T6b NIF plans, disassembly, and §11.3 benchmark summaries.
## Replaces all embedded Python helpers in tests/t6/run_t6_checks.sh and tests/t6b/run_t6b_checks.sh.
## Uses only std/[cmdline, syncio, strutils] so it builds cleanly on both PIN and NEXT.
import std/[cmdline, syncio, strutils]

type
  FuncEntry = object
    name: string
    body: string

  PackWidth = object
    name: string
    width: int

  KernelInfo = object
    width: int # -1 means no Pack[W] type (scalar/indexed)
    hasLanes: bool
    hasFull: bool
    hasPartStore: bool
    hasLoad: bool

proc fail(msg: string) =
  stderr.writeLine("FAIL: " & msg)
  quit(1)

proc readAll(path: string): string =
  try:
    readFile(path)
  except:
    fail("cannot read file: " & path)
    ""

func isWs(c: char): bool {.inline.} =
  c == ' ' or c == '\t' or c == '\r' or c == '\n'

func isDigit(c: char): bool {.inline.} =
  c >= '0' and c <= '9'

func isHexDigit(c: char): bool {.inline.} =
  (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f') or (c >= 'A' and c <= 'F')

func isWordChar(c: char): bool {.inline.} =
  (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_'

func skipWs(s: string; pos: int): int =
  result = pos
  while result < s.len and isWs(s[result]):
    inc result

func skipNonWs(s: string; pos: int): int =
  result = pos
  while result < s.len and not isWs(s[result]):
    inc result

func startsAt(s: string; pos: int; prefix: string): bool =
  if pos + prefix.len > s.len: return false
  for i in 0 ..< prefix.len:
    if s[pos + i] != prefix[i]: return false
  true

func countChar(s: string; c: char): int =
  result = 0
  for i in 0 ..< s.len:
    if s[i] == c: inc result

func findFrom(s, sub: string; start: int): int =
  if sub.len == 0: return start
  if start < 0 or start + sub.len > s.len: return -1
  for i in start .. s.len - sub.len:
    var matched = true
    for j in 0 ..< sub.len:
      if s[i + j] != sub[j]:
        matched = false
        break
    if matched: return i
  -1

func beforeAt(s: string): string =
  for i in 0 ..< s.len:
    if s[i] == '@':
      return s[0 ..< i]
  s

func readTok(s: string; pos: var int; stopCloseParen = false): string =
  let start = pos
  while pos < s.len and not isWs(s[pos]) and (not stopCloseParen or s[pos] != ')'):
    inc pos
  s[start ..< pos]

func splitLinesSimple(text: string): seq[string] =
  result = @[]
  var start = 0
  for i in 0 ..< text.len:
    if text[i] == '\n':
      var stop = i
      if stop > start and text[stop - 1] == '\r':
        dec stop
      result.add(text[start ..< stop])
      start = i + 1
  if start <= text.len:
    var stop = text.len
    if stop > start and text[stop - 1] == '\r':
      dec stop
    if start < text.len:
      result.add(text[start ..< stop])

func parsePosInt(s: string; ok: var bool): int =
  ok = false
  if s.len == 0: return 0
  var val = 0
  for i in 0 ..< s.len:
    if not isDigit(s[i]): return 0
    val = val * 10 + (ord(s[i]) - ord('0'))
  ok = true
  val

func parseFuncs(lines: seq[string]): seq[FuncEntry] =
  result = @[]
  var i = 0
  while i < lines.len:
    let line = lines[i]
    var p = skipWs(line, 0)
    if startsAt(line, p, "(func") or startsAt(line, p, "(proc"):
      p = skipNonWs(line, p)
      p = skipWs(line, p)
      if p < line.len and line[p] == ':':
        inc p
        let name = readTok(line, p)
        if name.len > 0:
          var buf = line
          var bal = countChar(line, '(') - countChar(line, ')')
          inc i
          while i < lines.len and bal > 0:
            buf.add('\n')
            buf.add(lines[i])
            bal += countChar(lines[i], '(') - countChar(lines[i], ')')
            inc i
          var replaced = false
          for j in 0 ..< result.len:
            if result[j].name == name:
              result[j].body = buf
              replaced = true
              break
          if not replaced:
            result.add(FuncEntry(name: name, body: buf))
          continue
    inc i

func findFuncBody(funcs: seq[FuncEntry]; name: string): string =
  for i in 0 ..< funcs.len:
    if funcs[i].name == name:
      return funcs[i].body
  ""

func parsePackWidths(lines: seq[string]): seq[PackWidth] =
  result = @[]
  var curPack = ""
  for i in 0 ..< lines.len:
    let line = lines[i]
    var p = skipWs(line, 0)
    if startsAt(line, p, "(type"):
      p = skipNonWs(line, p)
      p = skipWs(line, p)
      let tok = readTok(line, p)
      if tok.startsWith(":Pack."):
        curPack = tok[1 ..< tok.len]
    elif curPack.len > 0 and startsAt(line, p, "(at"):
      p = skipNonWs(line, p)
      p = skipWs(line, p)
      let tok = readTok(line, p)
      if tok.startsWith("Pack."):
        p = skipWs(line, p)
        let numStart = p
        while p < line.len and isDigit(line[p]):
          inc p
        if p > numStart:
          var ok = false
          let w = parsePosInt(line[numStart ..< p], ok)
          if ok:
            var updated = false
            for j in 0 ..< result.len:
              if result[j].name == curPack:
                result[j].width = w
                updated = true
                break
            if not updated:
              result.add(PackWidth(name: curPack, width: w))
            curPack = ""

func lookupPackWidth(packWidths: seq[PackWidth]; name: string): int =
  for i in 0 ..< packWidths.len:
    if packWidths[i].name == name:
      return packWidths[i].width
  -1

func kernelInfo(funcs: seq[FuncEntry]; packWidths: seq[PackWidth]; fnName: string): KernelInfo =
  let body = findFuncBody(funcs, fnName)
  result = default(KernelInfo)
  result.width = -1
  var pos = 0
  while true:
    let idx = findFrom(body, "(type", pos)
    if idx < 0: break
    var p = skipNonWs(body, idx)
    p = skipWs(body, p)
    let t1 = readTok(body, p)
    if t1.startsWith(":simdfonyPack.") and t1.len > ":simdfonyPack.".len:
      p = skipWs(body, p)
      let d1 = readTok(body, p)
      p = skipWs(body, p)
      let d2 = readTok(body, p)
      p = skipWs(body, p)
      let d3 = readTok(body, p)
      if d1 == "." and d2 == "." and d3 == ".":
        p = skipWs(body, p)
        let packTok = readTok(body, p, stopCloseParen = true)
        if packTok.len > 0:
          result.width = lookupPackWidth(packWidths, beforeAt(packTok))
          break
    pos = idx + 5
  result.hasLanes = body.contains("laneIndices.")
  result.hasFull = body.contains("hasFullBlock.")
  result.hasPartStore = body.contains("partBlockStore.")
  result.hasLoad = body.contains("fullBlockLoad.") or body.contains("partBlockLoad.")

func wrapperTargets(funcs: seq[FuncEntry]; prefix: string; found: var bool): seq[string] =
  result = @[]
  found = false
  for i in 0 ..< funcs.len:
    if funcs[i].name.startsWith(prefix):
      found = true
      let body = funcs[i].body
      var pos = 0
      while true:
        let idx = findFrom(body, "(call", pos)
        if idx < 0: break
        var p = skipNonWs(body, idx)
        p = skipWs(body, p)
        let callee = readTok(body, p, stopCloseParen = true)
        if callee.startsWith("tmp."):
          let base = beforeAt(callee)
          var seen = false
          for j in 0 ..< result.len:
            if result[j] == base:
              seen = true
              break
          if not seen:
            result.add(base)
        pos = idx + 5
      return

func formatWidths(ws: seq[int]): string =
  result = "["
  for i in 0 ..< ws.len:
    if i > 0: result.add(", ")
    if ws[i] < 0: result.add("None")
    else: result.add($ws[i])
  result.add("]")

func widthsMatch(a: seq[int]; b: openArray[int]): bool =
  if a.len != b.len: return false
  for i in 0 ..< a.len:
    if a[i] != b[i]: return false
  true

proc cmdMatrix(treePath, backend, plan, tail: string) =
  let lines = splitLinesSimple(readAll(treePath))
  let funcs = parseFuncs(lines)
  let packWidths = parsePackWidths(lines)

  let inBudget = ["affine", "blend", "tripleMinus"]
  for kname in inBudget:
    var found = false
    let targets = wrapperTargets(funcs, kname & ".", found)
    if targets.len < 1:
      fail(backend & "/" & plan & "/" & tail & ": missing targets for " & kname)
    var widths: seq[int] = @[]
    for t in targets:
      widths.add(kernelInfo(funcs, packWidths, t).width)
    if plan == "Array" or (backend == "n" and plan == "Auto"):
      if targets.len != 1:
        fail(backend & "/" & plan & "/" & tail & ": " & kname & " expected 1 body, got " & $targets.len)
      let ki = kernelInfo(funcs, packWidths, targets[0])
      if not (ki.width == -1 and ki.hasLanes and not ki.hasFull):
        fail(backend & "/" & plan & "/" & tail & ": " & kname & " expected indexed body")
    elif plan == "Scalar":
      let expectedOk =
        if backend == "n": widthsMatch(widths, [1])
        else: widthsMatch(widths, [-1])
      if not (targets.len == 1 and expectedOk):
        fail(backend & "/" & plan & "/" & tail & ": " & kname & " widths=" & formatWidths(widths))
    else:
      if backend == "c":
        if not widthsMatch(widths, [-1, 4, 8, 16]):
          fail(backend & "/" & plan & "/" & tail & ": " & kname & " widths=" & formatWidths(widths))
      else:
        if not widthsMatch(widths, [1, 4]):
          fail(backend & "/" & plan & "/" & tail & ": " & kname & " widths=" & formatWidths(widths))
      for idx in 1 ..< targets.len:
        let t = targets[idx]
        let ki = kernelInfo(funcs, packWidths, t)
        if not ki.hasFull:
          fail(backend & "/" & plan & "/" & tail & ": " & kname & " fixed body " & t & " missing hasFullBlock")
        if tail == "Padded":
          if not (ki.hasPartStore and not ki.hasLanes):
            fail(backend & "/" & plan & "/" & tail & ": " & kname & " expected padded tail")
        else:
          if not (ki.hasLanes and not ki.hasPartStore):
            fail(backend & "/" & plan & "/" & tail & ": " & kname & " expected scalar tail")

  if not (backend == "n" and plan == "Array"):
    let outBudget = ["constant", "offset", "six", "horner"]
    for kname in outBudget:
      var found = false
      let targets = wrapperTargets(funcs, kname & ".", found)
      var widths: seq[int] = @[]
      for t in targets:
        widths.add(kernelInfo(funcs, packWidths, t).width)
      if plan == "Array":
        if not (targets.len == 1 and widthsMatch(widths, [-1])):
          fail(backend & "/" & plan & "/" & tail & ": " & kname & " widths=" & formatWidths(widths))
      elif plan == "Scalar":
        let expectedOk =
          if backend == "n": widthsMatch(widths, [1])
          else: widthsMatch(widths, [-1])
        if not (targets.len == 1 and expectedOk):
          fail(backend & "/" & plan & "/" & tail & ": " & kname & " widths=" & formatWidths(widths))
      else:
        if backend == "c":
          if not widthsMatch(widths, [-1, 4, 8, 16]):
            fail(backend & "/" & plan & "/" & tail & ": " & kname & " widths=" & formatWidths(widths))
        else:
          if not widthsMatch(widths, [1, 4]):
            fail(backend & "/" & plan & "/" & tail & ": " & kname & " widths=" & formatWidths(widths))
        if kname == "constant":
          for t in targets:
            let ki = kernelInfo(funcs, packWidths, t)
            if ki.hasLoad:
              fail(backend & "/" & plan & "/" & tail & ": constant should NOT load dst!")

func padRight(s: string; width: int): string =
  result = s
  while result.len < width:
    result.add(' ')

func padLeft(s: string; width: int): string =
  if s.len >= width: return s
  result = newString(width - s.len)
  for i in 0 ..< result.len:
    result[i] = ' '
  result.add(s)

proc cmdPinParity(treePath, backend: string) =
  let lines = splitLinesSimple(readAll(treePath))
  let funcs = parseFuncs(lines)
  let packWidths = parsePackWidths(lines)
  let names = ["affine", "blend", "tripleMinus", "constant", "offset", "six", "horner"]
  for idx in 0 ..< names.len:
    let kname = names[idx]
    var found = false
    let targets = wrapperTargets(funcs, kname & ".", found)
    if not found:
      fail("missing " & kname)
    var widths: seq[int] = @[]
    for t in targets:
      widths.add(kernelInfo(funcs, packWidths, t).width)
    let got =
      if targets.len == 1:
        let ki = kernelInfo(funcs, packWidths, targets[0])
        if ki.width == -1 and ki.hasLanes and not ki.hasFull: "indexed"
        else: "fixed"
      else:
        "fixed"
    let want =
      if backend == "n" and idx < 3: "indexed"
      elif backend == "n" or backend == "c": "fixed"
      else:
        fail("unknown backend: " & backend)
        ""
    if got != want:
      fail("[" & backend & "] plan mismatch on " & kname & ": want=" & want & ", got=" & got)
    if want == "indexed":
      if not widthsMatch(widths, [-1]):
        fail("[" & backend & "] " & kname & ": expected indexed width [None], got " & formatWidths(widths))
    elif backend == "n":
      if not widthsMatch(widths, [1, 4]):
        fail("[" & backend & "] " & kname & ": expected native Pack widths [1, 4], got " & formatWidths(widths))
    else:
      if not widthsMatch(widths, [-1, 4, 8, 16]):
        fail("[" & backend & "] " & kname & ": expected C Pack widths [None, 4, 8, 16], got " & formatWidths(widths))
    echo "  plan [" & backend & "] " & padRight(kname, 12) & ": " & got

proc cmdT6bAmd64(treePath: string) =
  let lines = splitLinesSimple(readAll(treePath))
  let funcs = parseFuncs(lines)
  let packWidths = parsePackWidths(lines)

  let indexedNames = ["constant", "offset", "six", "horner", "blend"]
  for k in indexedNames:
    var found = false
    let ts = wrapperTargets(funcs, k & "With.", found)
    if not found: fail("missing " & k & "With")
    if ts.len != 1:
      fail("T6b amd64 " & k & ": expected 1 indexed body, got " & $ts.len)
    let ki = kernelInfo(funcs, packWidths, ts[0])
    if ki.width != -1:
      fail("T6b amd64 " & k & ": expected indexed body (no Pack), got Pack[" & $ki.width & "]")
    if not (ki.hasLanes and not ki.hasFull):
      fail("T6b amd64 " & k & ": not indexed!")

  let fixedNames = [
    "triplePlus", "tripleMinus", "triplePerm1", "triplePerm2",
    "readsDstTwoInputs", "fourInputs", "fourInputsReadsDst"
  ]
  for k in fixedNames:
    var found = false
    let ts = wrapperTargets(funcs, k & "With.", found)
    if not found: fail("missing " & k & "With")
    if ts.len != 2:
      fail("T6b amd64 " & k & ": expected 2 fixed bodies (Pack[1], Pack[4]), got " & $ts.len)
    var widths: seq[int] = @[]
    for t in ts:
      let ki = kernelInfo(funcs, packWidths, t)
      widths.add(ki.width)
      if not ki.hasFull:
        fail("T6b amd64 " & k & " (" & t & "): missing hasFullBlock")
      if ki.hasLanes:
        fail("T6b amd64 " & k & " (" & t & "): forbidden laneIndices emitted!")
    if not widthsMatch(widths, [1, 4]):
      fail("T6b amd64 " & k & ": expected Pack widths [1, 4], got " & formatWidths(widths))
    if not kernelInfo(funcs, packWidths, ts[1]).hasPartStore:
      fail("T6b amd64 " & k & ": Pack[4] missing padded tail!")

  echo "PASS [NIF T6b amd64] 5/5 (0..2 slices) = single indexed; 7/7 (3+ slices) = Pack[1]+Pack[4] padded, 0 indexed"

proc cmdT6bArm64(treePath: string) =
  let lines = splitLinesSimple(readAll(treePath))
  let funcs = parseFuncs(lines)
  let packWidths = parsePackWidths(lines)
  let names = ["constant", "offset", "six", "horner"]
  for k in names:
    var found = false
    let ts = wrapperTargets(funcs, k & "With.", found)
    if not found: fail("missing " & k & "With")
    if ts.len != 2:
      fail("Arm64 isolation FAILED on " & k & ": expected 2 fixed bodies (Pack[1], Pack[4]), got " & $ts.len)
    var widths: seq[int] = @[]
    for t in ts:
      let ki = kernelInfo(funcs, packWidths, t)
      widths.add(ki.width)
      if not ki.hasFull:
        fail("Arm64 isolation FAILED on " & k & " (" & t & "): missing hasFullBlock")
    if not widthsMatch(widths, [1, 4]):
      fail("Arm64 isolation FAILED on " & k & ": expected Pack widths [1, 4], got " & formatWidths(widths))
  echo "PASS [NIF arm64 isolation] arm64 ignores -d:simdfonyNextAmd64Policy (keeps safe PIN policy)"

func parseObjdumpHeader(line: string; sym: var string): bool =
  sym = ""
  if line.len < 5: return false
  var p = 0
  while p < line.len and isHexDigit(line[p]):
    inc p
  if p == 0 or p + 2 >= line.len: return false
  if line[p] != ' ' or line[p + 1] != '<': return false
  let symStart = p + 2
  let closeIdx = findFrom(line, ">:", symStart)
  if closeIdx <= symStart: return false
  sym = line[symStart ..< closeIdx]
  true

func isTmpKernelSym(sym: string): bool =
  if sym.len < 6: return false
  if not (sym.startsWith("tmp.") or sym.startsWith("tmp_")): return false
  var p = 4
  let dStart = p
  while p < sym.len and isDigit(sym[p]):
    inc p
  if p == dStart or p >= sym.len: return false
  if sym[p] != '.' and sym[p] != '_': return false
  p + 1 < sym.len

func hasWord(text, word: string): bool =
  var pos = 0
  while true:
    let idx = findFrom(text, word, pos)
    if idx < 0: return false
    let leftOk = idx == 0 or not isWordChar(text[idx - 1])
    let after = idx + word.len
    let rightOk = after >= text.len or not isWordChar(text[after])
    if leftOk and rightOk:
      return true
    pos = idx + 1

proc checkDisasmOne(label, path: string; expectOps: openArray[string]) =
  let lines = splitLinesSimple(readAll(path))
  var funcs: seq[string] = @[]
  var inTmp = false
  var curBody = ""
  for i in 0 ..< lines.len:
    var sym = ""
    if parseObjdumpHeader(lines[i], sym):
      if inTmp:
        funcs.add(curBody)
        curBody = ""
      inTmp = isTmpKernelSym(sym)
    elif inTmp:
      curBody.add(lines[i])
      curBody.add('\n')
  if inTmp:
    funcs.add(curBody)

  if funcs.len < 2:
    fail(label & ": expected >=2 tmp.* kernels, got " & $funcs.len)
  var missing: seq[string] = @[]
  for op in expectOps:
    var ok = false
    for f in funcs:
      if hasWord(f, op):
        ok = true
        break
    if not ok:
      missing.add(op)
  if missing.len > 0:
    fail(label & ": missing expected SIMD ops in tmp.*: " & missing.join(", "))
  var opsDisp = "("
  for i in 0 ..< expectOps.len:
    if i > 0: opsDisp.add(", ")
    opsDisp.add("'" & expectOps[i] & "'")
  opsDisp.add(")")
  echo "PASS [disasm NEXT " & label & "] verified " & opsDisp & " in " & $funcs.len & " tmp.* kernels"

proc cmdT6bDisasm(basePath, v3Path: string) =
  checkDisasmOne("base", basePath, ["mulps", "addps"])
  checkDisasmOne("v3", v3Path, ["vmulps", "vaddps"])

proc sortF64(xs: var seq[float64]) =
  for i in 1 ..< xs.len:
    let key = xs[i]
    var j = i - 1
    while j >= 0 and xs[j] > key:
      xs[j + 1] = xs[j]
      dec j
    xs[j + 1] = key

proc medianF64(xs: seq[float64]): float64 =
  if xs.len == 0:
    fail("cannot compute median of empty series")
  var tmp = xs
  sortF64(tmp)
  let mid = tmp.len div 2
  if (tmp.len and 1) == 1:
    tmp[mid]
  else:
    (tmp[mid - 1] + tmp[mid]) / 2.0

func fmt2(x: float64): string =
  var v = x
  var neg = false
  if v < 0.0:
    neg = true
    v = -v
  let scaled = int64(v * 100.0 + 0.5)
  let whole = scaled div 100
  let frac = scaled mod 100
  result = if neg: "-" else: ""
  result.add($whole)
  result.add('.')
  if frac < 10: result.add('0')
  result.add($frac)

func parseF64(s: string; ok: var bool): float64 =
  ok = false
  if s.len == 0: return 0.0
  var p = 0
  var neg = false
  if s[p] == '-':
    neg = true
    inc p
  elif s[p] == '+':
    inc p
  var val = 0.0
  var hasDigits = false
  while p < s.len and isDigit(s[p]):
    val = val * 10.0 + float64(ord(s[p]) - ord('0'))
    hasDigits = true
    inc p
  if p < s.len and s[p] == '.':
    inc p
    var place = 0.1
    while p < s.len and isDigit(s[p]):
      val += float64(ord(s[p]) - ord('0')) * place
      place *= 0.1
      hasDigits = true
      inc p
  if not hasDigits: return 0.0
  if p < s.len and (s[p] == 'e' or s[p] == 'E'):
    inc p
    var expNeg = false
    if p < s.len and s[p] == '-':
      expNeg = true
      inc p
    elif p < s.len and s[p] == '+':
      inc p
    var expVal = 0
    var hasExp = false
    while p < s.len and isDigit(s[p]):
      expVal = expVal * 10 + (ord(s[p]) - ord('0'))
      hasExp = true
      inc p
    if not hasExp: return 0.0
    var scale = 1.0
    for _ in 0 ..< expVal:
      scale *= 10.0
    if expNeg: val /= scale
    else: val *= scale
  if p != s.len: return 0.0
  ok = true
  if neg: -val else: val

proc readRunMedians(path: string): array[3, float64] =
  result = default(array[3, float64])
  var buckets: array[3, seq[float64]] = [newSeq[float64](0), newSeq[float64](0), newSeq[float64](0)]
  let lines = splitLinesSimple(readAll(path))
  for line in lines:
    let trimmed = line.strip()
    if trimmed.len == 0: continue
    let comma = trimmed.find(',')
    if comma < 0:
      fail("malformed benchmark CSV line in " & path & ": " & trimmed)
    var ok = false
    let id = parsePosInt(trimmed[0 ..< comma].strip(), ok)
    if not ok or id < 0 or id > 2:
      fail("invalid benchmark loop id in " & path & ": " & trimmed)
    var fok = false
    let ns = parseF64(trimmed[comma + 1 ..< trimmed.len].strip(), fok)
    if not fok:
      fail("invalid benchmark float in " & path & ": " & trimmed)
    buckets[id].add(ns)
  for i in 0 .. 2:
    result[i] = medianF64(buckets[i])

proc cmdT6bBench(root, hostV3Str: string) =
  var ok = false
  let hostV3 = parsePosInt(hostV3Str, ok)
  if not ok:
    fail("invalid host_v3 value: " & hostV3Str)
  let names = [
    "plain (control)",
    "simdLoop lit (x*k+3.25)",
    "simdLoop six (x+a+b+c+d+e+f)"
  ]
  echo padRight("Target", 8) & " " & padRight("Loop", 30) & " " &
       padLeft("PIN-pol ns", 11) & " " & padLeft("T6b-pol ns", 11) & " " &
       padLeft("Ratio med [min; max]", 24)
  var targets = @["base"]
  if hostV3 != 0:
    targets.add("v3")
  for target in targets:
    var pinRuns = default(array[10, array[3, float64]])
    var t6bRuns = default(array[10, array[3, float64]])
    for r in 1 .. 10:
      pinRuns[r - 1] = readRunMedians(root & "/run-" & $r & "-pinpol-" & target & ".csv")
      t6bRuns[r - 1] = readRunMedians(root & "/run-" & $r & "-nextpol-" & target & ".csv")
    for i in 0 .. 2:
      var pSeries: seq[float64] = @[]
      var tSeries: seq[float64] = @[]
      var ratios: seq[float64] = @[]
      for k in 0 ..< 10:
        pSeries.add(pinRuns[k][i])
        tSeries.add(t6bRuns[k][i])
        ratios.add(pinRuns[k][i] / t6bRuns[k][i])
      let pMed = medianF64(pSeries)
      let tMed = medianF64(tSeries)
      let rMed = medianF64(ratios)
      var rMin = ratios[0]
      var rMax = ratios[0]
      for k in 1 ..< ratios.len:
        if ratios[k] < rMin: rMin = ratios[k]
        if ratios[k] > rMax: rMax = ratios[k]
      echo padRight(target, 8) & " " & padRight(names[i], 30) & " " &
           padLeft(fmt2(pMed), 11) & " " & padLeft(fmt2(tMed), 11) & " " &
           padLeft(fmt2(rMed), 7) & "x [" & padLeft(fmt2(rMin), 5) & "; " &
           padLeft(fmt2(rMax), 6) & "]"

proc main() =
  if paramCount() < 1:
    fail("usage: checkt6 <matrix|pin-parity|t6b-amd64|t6b-arm64|t6b-disasm|t6b-bench> ...")
  let cmd = paramStr(1)
  case cmd
  of "matrix":
    if paramCount() != 5: fail("usage: checkt6 matrix <tree> <backend> <plan> <tail>")
    cmdMatrix(paramStr(2), paramStr(3), paramStr(4), paramStr(5))
  of "pin-parity":
    if paramCount() != 3: fail("usage: checkt6 pin-parity <tree> <backend>")
    cmdPinParity(paramStr(2), paramStr(3))
  of "t6b-amd64":
    if paramCount() != 2: fail("usage: checkt6 t6b-amd64 <tree>")
    cmdT6bAmd64(paramStr(2))
  of "t6b-arm64":
    if paramCount() != 2: fail("usage: checkt6 t6b-arm64 <tree>")
    cmdT6bArm64(paramStr(2))
  of "t6b-disasm":
    if paramCount() != 3: fail("usage: checkt6 t6b-disasm <base.s> <v3.s>")
    cmdT6bDisasm(paramStr(2), paramStr(3))
  of "t6b-bench":
    if paramCount() != 3: fail("usage: checkt6 t6b-bench <cache_root> <host_v3>")
    cmdT6bBench(paramStr(2), paramStr(3))
  else:
    fail("unknown subcommand: " & cmd)

main()
