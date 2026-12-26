## Portable reference implementations and plan-driven dispatch for classic
## byte slice operations: `findByte`, `countByte`, `isAscii` (T4b byte part).
## Callers (`simdfony/bytes`) validate `0 <= first <= x.len` once before entry.
import simdfony/execution
import simdfony/private/facts
import simdfony/private/plan
import simdfony/private/trusted/probe
import simdfony/private/trusted/bytescan

when sizeof(char) != 1:
  {.error: "Simdfony requires 1-byte char".}

func toU8*[T: byte | char](c: T): byte {.inline.} =
  when T is char: byte(ord(c))
  else: byte(c)

# --- Portable indexed reference loops (zero CPU probe) ---

func findBytePlain*[T: byte | char](x: openArray[T]; first: int; k: byte): int =
  let n = system.len(x)
  var i = first
  while system.`<`(i, n):
    if system.`==`(toU8(x[i]), k): return i
    inc i
  -1

func countBytePlain*[T: byte | char](x: openArray[T]; first: int; k: byte): int =
  let n = system.len(x)
  var i = first
  var total = 0
  while system.`<`(i, n):
    if system.`==`(toU8(x[i]), k): inc total
    inc i
  total

func isAsciiPlain*[T: byte | char](x: openArray[T]; first: int): bool =
  let n = system.len(x)
  var i = first
  while system.`<`(i, n):
    if system.`<=`(128'u8, toU8(x[i])): return false
    inc i
  true

# --- Dispatch helpers (at most 1 probe per call; 0 on empty/reference/short/prefix-hit) ---

func selectScanPath*(exec: Execution; rem: int; op: ScanOp): ScanPath {.inline.} =
  let cpu =
    if needsScanProbe(currentBuild, exec, rem, op): probeCpu()
    else: cpuNone
  chooseScan(currentBuild, cpu, exec, rem, op)

func findByteDispatch[T: byte | char](path: ScanPath; x: openArray[T];
                                      start: int; k: byte): int {.inline.} =
  case path
  of scanPlain: findBytePlain(x, start, k)
  of scanWord8:
    when hasNativeWords:
      swarFindByte(x, start, k)
    else:
      findBytePlain(x, start, k)
  of scanBlock16:
    when hasMultiX86:
      x86FindByte16(x, start, k)
    elif hasCNeon:
      neonFindByte16(x, start, k)
    else:
      findBytePlain(x, start, k)
  of scanBlock32:
    when hasMultiX86:
      x86FindByte32(x, start, k)
    else:
      findBytePlain(x, start, k)
  of scanBlock64:
    when hasMultiX86:
      x86FindByte64(x, start, k)
    else:
      findBytePlain(x, start, k)
  of scanSve:
    when hasCSve:
      sveFindByte(x, start, k)
    else:
      findBytePlain(x, start, k)
  of scanRvv:
    when hasCRvv:
      rvvFindByte(x, start, k)
    else:
      findBytePlain(x, start, k)

func countByteDispatch[T: byte | char](path: ScanPath; x: openArray[T];
                                       start: int; k: byte): int {.inline.} =
  case path
  of scanPlain: countBytePlain(x, start, k)
  of scanWord8:
    when hasNativeWords:
      swarCountByte(x, start, k)
    else:
      countBytePlain(x, start, k)
  of scanBlock16:
    when hasMultiX86:
      x86CountByte16(x, start, k)
    elif hasCNeon:
      neonCountByte16(x, start, k)
    else:
      countBytePlain(x, start, k)
  of scanBlock32:
    when hasMultiX86:
      x86CountByte32(x, start, k)
    else:
      countBytePlain(x, start, k)
  of scanBlock64:
    when hasMultiX86:
      x86CountByte64(x, start, k)
    else:
      countBytePlain(x, start, k)
  of scanSve:
    when hasCSve:
      sveCountByte(x, start, k)
    else:
      countBytePlain(x, start, k)
  of scanRvv:
    when hasCRvv:
      rvvCountByte(x, start, k)
    else:
      countBytePlain(x, start, k)

func isAsciiDispatch[T: byte | char](path: ScanPath; x: openArray[T];
                                     start: int): bool {.inline.} =
  case path
  of scanPlain: isAsciiPlain(x, start)
  of scanWord8:
    when hasNativeWords:
      swarIsAscii(x, start)
    else:
      isAsciiPlain(x, start)
  of scanBlock16:
    when hasMultiX86:
      x86IsAscii16(x, start)
    elif hasCNeon:
      neonIsAscii16(x, start)
    else:
      isAsciiPlain(x, start)
  of scanBlock32:
    when hasMultiX86:
      x86IsAscii32(x, start)
    else:
      isAsciiPlain(x, start)
  of scanBlock64:
    when hasMultiX86:
      x86IsAscii64(x, start)
    else:
      isAsciiPlain(x, start)
  of scanSve:
    when hasCSve:
      sveIsAscii(x, start)
    else:
      isAsciiPlain(x, start)
  of scanRvv:
    when hasCRvv:
      rvvIsAscii(x, start)
    else:
      isAsciiPlain(x, start)

# --- Entry points called by simdfony/bytes ---

func findByteImpl*[T: byte | char](exec: Execution; x: openArray[T];
                                   first: int; k: byte): int =
  let n = system.len(x)
  if system.`==`(first, n): return -1
  if system.`==`(exec, reference): return findBytePlain(x, first, k)
  # Short indexed prefix before CPU probe (§7.3)
  let prefixLim = scanPrefixLimit(exec, scanOpFind)
  var i = first
  if system.`<`(0, prefixLim):
    let rem0 = n - i
    let stopAt = if system.`<`(rem0, prefixLim): n else: i + prefixLim
    while system.`<`(i, stopAt):
      if system.`==`(toU8(x[i]), k): return i
      inc i
    if system.`==`(i, n): return -1
  let path = selectScanPath(exec, n - i, scanOpFind)
  findByteDispatch(path, x, i, k)

func countByteImpl*[T: byte | char](exec: Execution; x: openArray[T];
                                    first: int; k: byte): int =
  let n = system.len(x)
  if system.`==`(first, n): return 0
  if system.`==`(exec, reference): return countBytePlain(x, first, k)
  let path = selectScanPath(exec, n - first, scanOpCount)
  countByteDispatch(path, x, first, k)

func isAsciiImpl*[T: byte | char](exec: Execution; x: openArray[T];
                                  first: int): bool =
  let n = system.len(x)
  if system.`==`(first, n): return true
  if system.`==`(exec, reference): return isAsciiPlain(x, first)
  let path = selectScanPath(exec, n - first, scanOpAscii)
  isAsciiDispatch(path, x, first)

# --- Isolated trace/measurement adapter (-d:simdfonyTracePlan, §6.1) ---

when flagTracePlan:
  proc traceFindByte*[T: byte | char](t: var PlanTrace; exec: Execution;
                                      x: openArray[T]; first: int; k: byte): int =
    let n = system.len(x)
    if system.`==`(first, n): return -1
    if system.`==`(exec, reference):
      discard traceScan(t, currentBuild, cpuNone, exec, n - first, scanOpFind)
      return findBytePlain(x, first, k)
    let prefixLim = scanPrefixLimit(exec, scanOpFind)
    var i = first
    if system.`<`(0, prefixLim):
      let rem0 = n - i
      let stopAt = if system.`<`(rem0, prefixLim): n else: i + prefixLim
      while system.`<`(i, stopAt):
        if system.`==`(toU8(x[i]), k): return i
        inc i
      if system.`==`(i, n): return -1
    let rem = n - i
    let cpu = if needsScanProbe(currentBuild, exec, rem, scanOpFind): probeCpu() else: cpuNone
    let path = traceScan(t, currentBuild, cpu, exec, rem, scanOpFind)
    findByteDispatch(path, x, i, k)

  proc traceCountByte*[T: byte | char](t: var PlanTrace; exec: Execution;
                                       x: openArray[T]; first: int; k: byte): int =
    let n = system.len(x)
    if system.`==`(first, n): return 0
    let rem = n - first
    let cpu = if needsScanProbe(currentBuild, exec, rem, scanOpCount): probeCpu() else: cpuNone
    let path = traceScan(t, currentBuild, cpu, exec, rem, scanOpCount)
    countByteDispatch(path, x, first, k)

  proc traceIsAscii*[T: byte | char](t: var PlanTrace; exec: Execution;
                                     x: openArray[T]; first: int): bool =
    let n = system.len(x)
    if system.`==`(first, n): return true
    let rem = n - first
    let cpu = if needsScanProbe(currentBuild, exec, rem, scanOpAscii): probeCpu() else: cpuNone
    let path = traceScan(t, currentBuild, cpu, exec, rem, scanOpAscii)
    isAsciiDispatch(path, x, first)
