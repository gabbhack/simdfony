## Transitive native call-graph allocator scanner for `tools/allocations.sh` (R8).
## Parses `objdump -d -Mintel --no-show-raw-insn` output, walks all functions
## transitively reachable from `checkNoAllocRegion` via call/jump edges, and fails
## on allocator calls and unresolved indirect branches outside known compiler idioms.
import std/[algorithm, cmdline, parseutils, syncio, strutils]

func isHexStr(s: string): bool =
  if s.len == 0:
    return false
  for c in s:
    if c notin {'0' .. '9', 'a' .. 'f', 'A' .. 'F'}:
      return false
  true

func parseFuncHeader(line: string): string =
  # Matches: "00000000004030a0 <symbol>:"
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

func stripObjdumpOffset(sym: string): string =
  # Strip ONLY a trailing objdump hex offset (`+0x<hex>` or `-0x<hex>`),
  # preserving `+` / `-` characters inside operator symbol names (e.g. `&+.0.mod`).
  let plusOff = sym.rfind("+0x")
  if plusOff > 0 and isHexStr(sym[plusOff + 3 .. ^1]):
    return sym[0 ..< plusOff]
  let minusOff = sym.rfind("-0x")
  if minusOff > 0 and isHexStr(sym[minusOff + 3 .. ^1]):
    return sym[0 ..< minusOff]
  sym

func hexInt(s: string): int =
  result = 0
  if s.len == 0 or s.len > 15 or parseHex(s, result) != s.len:
    return -1

func knownIndirect(lines: seq[string], i: int, owner, op, reg: string): bool =
  if i < 5:
    return false
  let local = "<" & owner & "+0x"
  let cmp = lines[i - 5].splitWhitespace()
  if cmp.len < 3 or cmp[1] != "cmp":
    return false
  let guard = lines[i - 4].splitWhitespace()
  if guard.len != 4 or guard[1] != "ja" or not guard[3].startsWith(local):
    return false
  let scale = lines[i - 3].splitWhitespace()
  let base = lines[i - 2].splitWhitespace()
  let use = lines[i - 1].splitWhitespace()
  if scale.len != 3 or base.len != 6 or base[1] != "lea" or base[3] != "#":
    return false

  # system/openarrays: the overflow path calls oomHandler(high(int)).
  if op == "call":
    if i < 6:
      return false
    let limit = lines[i - 6].splitWhitespace()
    return
      owner.startsWith("toOpenArray.") and reg == "rax" and limit.len == 3 and
      limit[1] == "movabs" and limit[2] == "r10,0x3fffffffffffffff" and
      cmp[2] == "r10,QWORD" and scale[1] == "movabs" and
      scale[2] == "rdi,0x7fffffffffffffff" and base[2].startsWith("rax,[rip+") and
      use.len == 5 and use[1] == "mov" and use[2] == "rax,QWORD" and use[3] == "PTR" and
      use[4] == "[rax]"

  # Nimony emits bounded case dispatch into fixed-stride blocks. Require both
  # bounds to be local and the full table to end exactly at the guard target.
  # The graph already scans every instruction in these blocks.
  if op != "jmp" or reg notin ["r10", "r11"]:
    return false
  let index = if reg == "r10": "r11" else: "r10"
  let factor = index & "," & index & ","
  if cmp.len != 3 or not cmp[2].startsWith(index & ",0x") or scale[1] != "imul" or
      not scale[2].startsWith(factor & "0x") or base[2] != reg & ",[rip+0x6]" or
      not base[5].startsWith(local) or use.len != 3 or use[1] != "add" or
      use[2] != reg & "," & index:
    return false
  let maxIndex = hexInt(cmp[2][index.len + 1 .. ^1])
  let stride = hexInt(scale[2][factor.len .. ^1])
  let start = hexInt(base[4])
  let size = hexInt(guard[2]) - start
  start >= 0 and stride > 0 and size > 0 and size mod stride == 0 and
    size div stride == maxIndex + 1

const Unresolved = "unresolved indirect branch: "

func isPrefix(token: string): bool =
  token.startsWith("rex") or
    token in [
      "notrack", "bnd", "data16", "addr32", "cs", "ds", "es", "fs", "gs", "ss", "lock",
      "rep", "repz", "repnz", "xacquire", "xrelease",
    ]

func parseJumpOrCallTarget(lines: seq[string], i: int, owner: string): string =
  # Matches instruction lines like: "  4034e2: call 40e1c0 <target+0x10>"
  let line = lines[i]
  let colon = line.find(':')
  if colon <= 0:
    return ""
  let rest = line[colon + 1 .. ^1].strip()
  let toks = rest.splitWhitespace()
  var op = 0
  while op < toks.len and isPrefix(toks[op]):
    inc op
  if op + 1 >= toks.len:
    return ""
  let mnem = toks[op]
  if mnem != "call" and mnem != "callq" and not (mnem.len >= 2 and mnem[0] == 'j'):
    return ""
  let operand = toks[op + 1]
  if not isHexStr(operand):
    if knownIndirect(lines, i, owner, mnem, operand):
      return ""
    return Unresolved & line.strip()
  if op + 2 >= toks.len:
    return ""
  let raw = toks[op + 2]
  if raw.len < 3 or raw[0] != '<':
    return ""
  let endIdx = raw.rfind('>')
  if endIdx <= 1:
    return ""
  stripObjdumpOffset(raw[1 ..< endIdx])

func baseSymbol(sym: string): string =
  var stop = sym.len
  let dot = sym.find('.')
  if dot >= 0 and dot < stop:
    stop = dot
  let at = sym.find('@')
  if at >= 0 and at < stop:
    stop = at
  sym[0 ..< stop]

func isStopLeaf(sym: string): bool =
  # Full symbols shared by PIN and NEXT. Never hide an application callback
  # just because it has the same short name or starts with "raise".
  # Only fatal std handlers and dealloc's internal free-list bookkeeping
  # (which reaches llAlloc even via static-string cleanup) end the walk.
  sym in [
    "failedAssertImpl.0.assy765wm", "quit.2.syn1lfpjv", "panic.0.sysvq0asl",
    "raiseViewIndexError.0.sysvq0asl", "raiseIndexError3.0.Ice8haj1.sysvq0asl",
    "dealloc.1.sysvq0asl",
  ]

func isAllocator(sym: string): bool =
  let b = baseSymbol(sym).toLowerAscii()
  const allocNames = [
    "malloc", "calloc", "realloc", "mi_malloc", "mi_calloc", "mi_realloc", "rawalloc",
    "alloc", "alloc0", "allocimpl", "allocshared", "allocshared0", "allocpages",
    "llalloc", "getbigchunk", "gethugechunk", "newseq", "newsequninitialized",
    "prepareseqadd", "setlen", "growobj", "newobj", "nimnewobj",
  ]
  for name in allocNames:
    if b == name or b.startsWith(name & "_"):
      return true
  false

proc findOrAdd(names: var seq[string], edges: var seq[seq[int]], sym: string): int =
  for i in 0 ..< names.len:
    if names[i] == sym:
      return i
  result = names.len
  names.add sym
  edges.add @[]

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
  if paramCount() != 1:
    errLine("usage: checkallocs <objdump.s>")
    quit(2)

  let lines = readAll(paramStr(1)).splitLines()
  var names: seq[string] = @[]
  var edges: seq[seq[int]] = @[]
  var curIdx = -1

  var rootNames: seq[string] = @[]
  for i in 0 ..< lines.len:
    let hdr = parseFuncHeader(lines[i])
    if hdr.len > 0:
      curIdx = findOrAdd(names, edges, hdr)
      if baseSymbol(hdr) == "checkNoAllocRegion":
        rootNames.add hdr
      continue
    if curIdx >= 0:
      let target = parseJumpOrCallTarget(lines, i, names[curIdx])
      if target.len > 0 and target != names[curIdx]:
        let tid = findOrAdd(names, edges, target)
        var dup = false
        for e in edges[curIdx]:
          if e == tid:
            dup = true
            break
        if not dup:
          edges[curIdx].add tid

  rootNames.sort()
  if rootNames.len == 0:
    errLine("FAIL: checkNoAllocRegion symbol not found in native ELF")
    quit(1)

  # Sort outgoing edge lists by target name for deterministic BFS call chains.
  for u in 0 ..< edges.len:
    for i in 1 ..< edges[u].len:
      let key = edges[u][i]
      let keyName = names[key]
      var j = i - 1
      while j >= 0 and names[edges[u][j]] > keyName:
        edges[u][j + 1] = edges[u][j]
        dec j
      edges[u][j + 1] = key

  var visited = newSeq[bool](names.len)
  var parent = newSeq[int](names.len)
  for i in 0 ..< parent.len:
    parent[i] = -1

  var queue: seq[int] = @[]
  var qHead = 0
  for rn in rootNames:
    for idx in 0 ..< names.len:
      if names[idx] == rn:
        visited[idx] = true
        queue.add idx
        break

  var visitedCount = queue.len
  var hitNodes: seq[int] = @[]

  while qHead < queue.len:
    let u = queue[qHead]
    inc qHead
    for v in edges[u]:
      if visited[v]:
        continue
      visited[v] = true
      parent[v] = u
      inc visitedCount
      if names[v].startsWith(Unresolved) or isAllocator(names[v]):
        hitNodes.add v
        continue
      if not isStopLeaf(names[v]):
        queue.add v

  if hitNodes.len > 0:
    for h in hitNodes:
      var chain: seq[string] = @[]
      var cur = h
      while cur >= 0:
        chain.add names[cur]
        cur = parent[cur]
      var chainStr = ""
      for i in countdown(chain.len - 1, 0):
        if chainStr.len > 0:
          chainStr.add " -> "
        chainStr.add chain[i]
      if names[h].startsWith(Unresolved):
        errLine("FAIL: " & names[h])
      else:
        errLine(
          "FAIL: reachable allocator call in native checkNoAllocRegion: " & names[h]
        )
      errLine("  call chain: " & chainStr)
    quit(1)

  echo "Native transitive call-graph ok: ",
    visitedCount, " reachable functions from ", rootNames[0], ", 0 allocator calls"

main()
