## Portable reference implementations and plan-driven dispatch for classic
## byte slice operations: `findByte`, `countByte`, `isAscii` (T4b byte part).
## Callers (`simdfony/bytes`) validate `0 <= first <= x.len` once before entry.
##
## Architecture:
## - Each operation has ONE shared body template (`runFindByte`, `runCountByte`,
##   `runIsAscii`) instantiated by production `func`s and (under
##   `-d:simdfonyTracePlan`) the isolated `trace*` adapters so traced tests
##   always execute the exact production prefix/dispatch logic with zero
##   runtime overhead in normal release builds.
## - Cold SIMD/SWAR dispatch lives in `{.noinline.}` `*Slow` helpers so hot
##   short-hit callers keep a compact, leaf, canary-free fast path.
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

# --- Out-of-line slow dispatchers (keeps short-hit fast path compact & spill-free) ---

func findByteSlow[T: byte | char](exec: Execution; x: openArray[T];
                                  start: int; k: byte): int {.noinline.} =
  let path = selectScanPath(exec, system.len(x) - start, scanOpFind)
  findByteDispatch(path, x, start, k)

func countByteSlow[T: byte | char](exec: Execution; x: openArray[T];
                                   first: int; k: byte): int {.noinline.} =
  let path = selectScanPath(exec, system.len(x) - first, scanOpCount)
  countByteDispatch(path, x, first, k)

func isAsciiSlow[T: byte | char](exec: Execution; x: openArray[T];
                                 first: int): bool {.noinline.} =
  let path = selectScanPath(exec, system.len(x) - first, scanOpAscii)
  isAsciiDispatch(path, x, first)

# --- Single-source shared bodies (used by both production funcs and trace adapters) ---

template runFindBytePrefix(x, first, k, onSlow: untyped): untyped =
  block:
    let n = system.len(x)
    var i = first
    let rem0 = n - i
    let stopAt = if system.`<`(rem0, scanPrefixBytes): n else: i + scanPrefixBytes
    var hit = -1
    while system.`<`(i, stopAt):
      if system.`==`(toU8(x[i]), k):
        hit = i
        break
      inc i
    if system.`<=`(0, hit):
      hit
    elif system.`==`(i, n):
      -1
    else:
      onSlow(i)

template runFindByte(exec, x, first, k, onRef, onSlow: untyped): untyped =
  block:
    let n = system.len(x)
    if system.`==`(first, n):
      -1
    elif system.`==`(exec, reference):
      onRef(n - first)
      findBytePlain(x, first, k)
    else:
      runFindBytePrefix(x, first, k, onSlow)

template runCountByte(exec, x, first, k, onRef, onSlow: untyped): untyped =
  block:
    let n = system.len(x)
    if system.`==`(first, n):
      0
    elif system.`==`(exec, reference):
      onRef(n - first)
      countBytePlain(x, first, k)
    else:
      onSlow(first)

template runIsAscii(exec, x, first, onRef, onSlow: untyped): untyped =
  block:
    let n = system.len(x)
    if system.`==`(first, n):
      true
    elif system.`==`(exec, reference):
      onRef(n - first)
      isAsciiPlain(x, first)
    else:
      onSlow(first)

# --- Production entry points called by simdfony/bytes ---

func findByteAutoImpl*[T: byte | char](x: openArray[T]; first: int;
                                       k: byte): int {.inline.} =
  template onSlow(i: int): int = findByteSlow(autoSelect, x, i, k)
  runFindBytePrefix(x, first, k, onSlow)

func findByteImpl*[T: byte | char](exec: Execution; x: openArray[T];
                                   first: int; k: byte): int {.inline.} =
  template onRef(rem: int) = discard
  template onSlow(i: int): int = findByteSlow(exec, x, i, k)
  runFindByte(exec, x, first, k, onRef, onSlow)

func countByteImpl*[T: byte | char](exec: Execution; x: openArray[T];
                                    first: int; k: byte): int {.inline.} =
  template onRef(rem: int) = discard
  template onSlow(i: int): int = countByteSlow(exec, x, i, k)
  runCountByte(exec, x, first, k, onRef, onSlow)

func isAsciiImpl*[T: byte | char](exec: Execution; x: openArray[T];
                                  first: int): bool {.inline.} =
  template onRef(rem: int) = discard
  template onSlow(i: int): bool = isAsciiSlow(exec, x, i)
  runIsAscii(exec, x, first, onRef, onSlow)

# --- Isolated trace/measurement adapter (-d:simdfonyTracePlan, §6.1) ---
# Expands the exact same `run*` bodies as production so trace tests cannot diverge.

when flagTracePlan:
  proc selectScanPathTraced*(t: var PlanTrace; exec: Execution;
                             rem: int; op: ScanOp): ScanPath {.inline.} =
    let cpu =
      if needsScanProbe(currentBuild, exec, rem, op): probeCpu()
      else: cpuNone
    traceScan(t, currentBuild, cpu, exec, rem, op)

  proc findByteSlowTraced[T: byte | char](t: var PlanTrace; exec: Execution;
                                          x: openArray[T]; start: int;
                                          k: byte): int {.noinline.} =
    let path = selectScanPathTraced(t, exec, system.len(x) - start, scanOpFind)
    findByteDispatch(path, x, start, k)

  proc countByteSlowTraced[T: byte | char](t: var PlanTrace; exec: Execution;
                                           x: openArray[T]; first: int;
                                           k: byte): int {.noinline.} =
    let path = selectScanPathTraced(t, exec, system.len(x) - first, scanOpCount)
    countByteDispatch(path, x, first, k)

  proc isAsciiSlowTraced[T: byte | char](t: var PlanTrace; exec: Execution;
                                         x: openArray[T]; first: int): bool {.noinline.} =
    let path = selectScanPathTraced(t, exec, system.len(x) - first, scanOpAscii)
    isAsciiDispatch(path, x, first)

  proc traceFindByte*[T: byte | char](t: var PlanTrace; exec: Execution;
                                      x: openArray[T]; first: int; k: byte): int =
    template onRef(rem: int) =
      discard traceScan(t, currentBuild, cpuNone, exec, rem, scanOpFind)
    template onSlow(i: int): int = findByteSlowTraced(t, exec, x, i, k)
    runFindByte(exec, x, first, k, onRef, onSlow)

  proc traceCountByte*[T: byte | char](t: var PlanTrace; exec: Execution;
                                       x: openArray[T]; first: int; k: byte): int =
    template onRef(rem: int) =
      discard traceScan(t, currentBuild, cpuNone, exec, rem, scanOpCount)
    template onSlow(i: int): int = countByteSlowTraced(t, exec, x, i, k)
    runCountByte(exec, x, first, k, onRef, onSlow)

  proc traceIsAscii*[T: byte | char](t: var PlanTrace; exec: Execution;
                                     x: openArray[T]; first: int): bool =
    template onRef(rem: int) =
      discard traceScan(t, currentBuild, cpuNone, exec, rem, scanOpAscii)
    template onSlow(i: int): bool = isAsciiSlowTraced(t, exec, x, i)
    runIsAscii(exec, x, first, onRef, onSlow)
