## Transitive native call-graph allocator scanner for `tools/allocations.sh` (R8).
## Parses `objdump -d -Mintel --no-show-raw-insn` output, walks all functions
## transitively reachable from `checkNoAllocRegion` via call/jump edges, and fails
## if any reachable non-panic/non-deallocator function invokes a heap allocator.
import std/[algorithm, cmdline, syncio, strutils]

func isHexStr(s: string): bool =
  if s.len == 0: return false
  for c in s:
    if c notin {'0'..'9', 'a'..'f', 'A'..'F'}: return false
  true

func parseFuncHeader(line: string): string =
  # Matches: "00000000004030a0 <symbol>:"
  let sp = line.find(' ')
  if sp <= 0 or not isHexStr(line[0 ..< sp]): return ""
  var i = sp
  while i < line.len and (line[i] == ' ' or line[i] == '\t'): inc i
  if i >= line.len or line[i] != '<': return ""
  let closeIdx = line.find(">:", i + 1)
  if closeIdx <= i + 1: return ""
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

func parseJumpOrCallTarget(line: string): string =
  # Matches instruction lines like: "  4034e2: call 40e1c0 <target+0x10>"
  let colon = line.find(':')
  if colon <= 0: return ""
  let rest = line[colon + 1 .. ^1].strip()
  let toks = rest.splitWhitespace()
  if toks.len < 3: return ""
  let mnem = toks[0]
  if mnem != "call" and mnem != "jmp" and not (mnem.len >= 2 and mnem[0] == 'j'):
    return ""
  if not isHexStr(toks[1]): return ""
  let raw = toks[2]
  if raw.len < 3 or raw[0] != '<': return ""
  let endIdx = raw.find('>')
  if endIdx <= 1: return ""
  stripObjdumpOffset(raw[1 ..< endIdx])

func baseSymbol(sym: string): string =
  var stop = sym.len
  let dot = sym.find('.')
  if dot >= 0 and dot < stop: stop = dot
  let at = sym.find('@')
  if at >= 0 and at < stop: stop = at
  sym[0 ..< stop]

func isStopLeaf(sym: string): bool =
  # Do not descend inside fatal noreturn panic/abort leaves or heap deallocators
  # (Nimony emits dead-tag `if tag == 0xff: destroyHeapStr(s)` checks on static
  # strings, and `dealloc`'s internal free-list bookkeeping links to `llAlloc`).
  let b = baseSymbol(sym)
  case b
  of "failedAssertImpl", "failNoAlloc",
     "failLengthMismatch", "failInvalidRange", "failScratchShort",
     "failSpanOverlap", "failInvalidIndex",
     "sysFatal", "panic", "quit",
     "destroyHeapStr", "dealloc", "deallocImpl", "deallocShared",
     "deallocBigChunk", "deallocOwnedCell":
    return true
  else:
    if b.len >= 6 and b.startsWith("raise") and b[5] in {'A'..'Z'}:
      return true
    return false

func isAllocator(sym: string): bool =
  let b = baseSymbol(sym).toLowerAscii()
  const allocNames = [
    "malloc", "calloc", "realloc", "mi_malloc", "mi_calloc", "mi_realloc",
    "rawalloc", "alloc", "alloc0", "allocimpl", "allocshared", "allocshared0",
    "allocpages", "llalloc", "getbigchunk", "gethugechunk",
    "newseq", "newsequninitialized", "prepareseqadd", "setlen",
    "growobj", "newobj", "nimnewobj"
  ]
  for name in allocNames:
    if b == name or b.startsWith(name & "_"):
      return true
  false

proc findOrAdd(names: var seq[string]; edges: var seq[seq[int]]; sym: string): int =
  for i in 0 ..< names.len:
    if names[i] == sym: return i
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

  let content = readAll(paramStr(1))
  var names: seq[string] = @[]
  var edges: seq[seq[int]] = @[]
  var curIdx = -1

  for line in content.splitLines():
    let hdr = parseFuncHeader(line)
    if hdr.len > 0:
      curIdx = findOrAdd(names, edges, hdr)
      continue
    if curIdx >= 0:
      let target = parseJumpOrCallTarget(line)
      if target.len > 0 and target != names[curIdx]:
        let tid = findOrAdd(names, edges, target)
        var dup = false
        for e in edges[curIdx]:
          if e == tid:
            dup = true
            break
        if not dup:
          edges[curIdx].add tid

  var rootNames: seq[string] = @[]
  for s in names:
    if "checkNoAllocRegion" in s:
      rootNames.add s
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
  for i in 0 ..< parent.len: parent[i] = -1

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
      if visited[v]: continue
      visited[v] = true
      parent[v] = u
      inc visitedCount
      if isAllocator(names[v]):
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
        if chainStr.len > 0: chainStr.add " -> "
        chainStr.add chain[i]
      errLine("FAIL: reachable allocator call in native checkNoAllocRegion: " & names[h])
      errLine("  call chain: " & chainStr)
    quit(1)

  echo "Native transitive call-graph ok: ", visitedCount,
       " reachable functions from ", rootNames[0], ", 0 allocator calls"

main()
