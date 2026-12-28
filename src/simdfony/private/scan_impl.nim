## Portable reference implementations and plan-driven dispatch for text/JSON
## byte boundary scans: `scanUntil2OrBelow`, `findAnyByte`, `skipWhileIn`,
## `skipWhileInRange` (T3a, §7.1–7.3).
## Callers (`simdfony/bytes`) validate `first`, `lo <= hi`, and `1 <= K <= 8` once before entry.
##
## Architecture:
## - Single shared body template per operation (`runScanUntil*`, `runFindAny*`,
##   `runSkipIn*`, `runSkipRange*`) instantiated by production `func`s and
##   (under `-d:simdfonyTracePlan`) the isolated `trace*` adapters.
## - Dedicated `*AutoImpl` entry points omit the runtime `exec` argument so
##   6-register x86-64 calls (notably `scanUntil2OrBelow`) avoid a 7th stack
##   argument and `exec == reference` check on every short-hit call.
## - Cold SIMD/SWAR dispatch lives in `{.noinline.}` `*Slow` helpers so hot
##   short-hit callers keep a compact, stack-canary-free prefix loop.
import simdfony/execution
import simdfony/byte_types
import simdfony/private/facts
import simdfony/private/plan
import simdfony/private/trusted/bytescan
import simdfony/private/bytes_impl

when sizeof(char) != 1:
  {.error: "Simdfony requires 1-byte char".}

func byteInKeys[K: static[int]](u: byte; keys: array[K, byte]): bool {.inline.} =
  var hit = system.`==`(u, keys[0])
  when K >= 2: hit = hit or system.`==`(u, keys[1])
  when K >= 3: hit = hit or system.`==`(u, keys[2])
  when K >= 4: hit = hit or system.`==`(u, keys[3])
  when K >= 5: hit = hit or system.`==`(u, keys[4])
  when K >= 6: hit = hit or system.`==`(u, keys[5])
  when K >= 7: hit = hit or system.`==`(u, keys[6])
  when K >= 8: hit = hit or system.`==`(u, keys[7])
  hit

# --- Portable indexed reference loops (zero CPU probe) ---

func scanUntilPlain*[T: byte | char](x: openArray[T]; first: int;
                                     a, b, below: byte;
                                     initSeen: bool = false): ByteRun =
  let n = system.len(x)
  var i = first
  var highBits: byte = if initSeen: 0x80'u8 else: 0'u8
  while system.`<`(i, n):
    let u = toU8(x[i])
    if system.`==`(u, a) or system.`==`(u, b) or system.`<`(u, below):
      return (stop: i, nonAscii: not system.`==`(highBits and 0x80'u8, 0'u8))
    highBits = highBits or u
    inc i
  (stop: n, nonAscii: not system.`==`(highBits and 0x80'u8, 0'u8))

func findAnyPlain*[K: static[int]; T: byte | char](x: openArray[T]; first: int;
                                                   keys: array[K, byte]): int =
  let n = system.len(x)
  var i = first
  while system.`<`(i, n):
    if byteInKeys(toU8(x[i]), keys): return i
    inc i
  -1

func skipInPlain*[K: static[int]; T: byte | char](x: openArray[T]; first: int;
                                                  keys: array[K, byte]): int =
  let n = system.len(x)
  var i = first
  while system.`<`(i, n):
    if not byteInKeys(toU8(x[i]), keys): return i
    inc i
  n

func skipRangePlain*[T: byte | char](x: openArray[T]; first: int;
                                     lo, hi: byte): int =
  let n = system.len(x)
  var i = first
  while system.`<`(i, n):
    let u = toU8(x[i])
    if system.`<`(u, lo) or system.`<`(hi, u): return i
    inc i
  n

# --- Path dispatchers ---

func scanUntilDispatch[T: byte | char](path: ScanPath; x: openArray[T]; start: int;
                                       a, b, below: byte; initSeen: bool): ByteRun {.inline.} =
  case path
  of scanPlain: scanUntilPlain(x, start, a, b, below, initSeen)
  of scanWord8:
    when hasNativeWords:
      swarScanUntil(x, start, a, b, below, initSeen)
    else:
      scanUntilPlain(x, start, a, b, below, initSeen)
  of scanBlock16:
    when hasMultiX86:
      x86ScanUntil16(x, start, a, b, below, initSeen)
    elif hasCNeon:
      neonScanUntil16(x, start, a, b, below, initSeen)
    else:
      scanUntilPlain(x, start, a, b, below, initSeen)
  of scanBlock32:
    when hasMultiX86:
      x86ScanUntil32(x, start, a, b, below, initSeen)
    else:
      scanUntilPlain(x, start, a, b, below, initSeen)
  of scanBlock64:
    when hasMultiX86:
      x86ScanUntil64(x, start, a, b, below, initSeen)
    else:
      scanUntilPlain(x, start, a, b, below, initSeen)
  of scanSve:
    when hasCSve:
      sveScanUntil(x, start, a, b, below, initSeen)
    else:
      scanUntilPlain(x, start, a, b, below, initSeen)
  of scanRvv:
    when hasCRvv:
      rvvScanUntil(x, start, a, b, below, initSeen)
    else:
      scanUntilPlain(x, start, a, b, below, initSeen)

func findAnyDispatch[K: static[int]; T: byte | char](path: ScanPath; x: openArray[T];
                                                     start: int;
                                                     keys: array[K, byte]): int {.inline.} =
  case path
  of scanPlain: findAnyPlain(x, start, keys)
  of scanWord8:
    when hasNativeWords:
      swarFindAny(x, start, keys)
    else:
      findAnyPlain(x, start, keys)
  of scanBlock16:
    when hasMultiX86:
      x86FindAny16(x, start, keys)
    elif hasCNeon:
      neonFindAny16(x, start, keys)
    else:
      findAnyPlain(x, start, keys)
  of scanBlock32:
    when hasMultiX86:
      x86FindAny32(x, start, keys)
    else:
      findAnyPlain(x, start, keys)
  of scanBlock64:
    when hasMultiX86:
      x86FindAny64(x, start, keys)
    else:
      findAnyPlain(x, start, keys)
  of scanSve:
    when hasCSve:
      sveFindAny(x, start, keys)
    else:
      findAnyPlain(x, start, keys)
  of scanRvv:
    when hasCRvv:
      rvvFindAny(x, start, keys)
    else:
      findAnyPlain(x, start, keys)

func skipInDispatch[K: static[int]; T: byte | char](path: ScanPath; x: openArray[T];
                                                    start: int;
                                                    keys: array[K, byte]): int {.inline.} =
  case path
  of scanPlain: skipInPlain(x, start, keys)
  of scanWord8:
    when hasNativeWords:
      swarSkipIn(x, start, keys)
    else:
      skipInPlain(x, start, keys)
  of scanBlock16:
    when hasMultiX86:
      x86SkipIn16(x, start, keys)
    elif hasCNeon:
      neonSkipIn16(x, start, keys)
    else:
      skipInPlain(x, start, keys)
  of scanBlock32:
    when hasMultiX86:
      x86SkipIn32(x, start, keys)
    else:
      skipInPlain(x, start, keys)
  of scanBlock64:
    when hasMultiX86:
      x86SkipIn64(x, start, keys)
    else:
      skipInPlain(x, start, keys)
  of scanSve:
    when hasCSve:
      sveSkipIn(x, start, keys)
    else:
      skipInPlain(x, start, keys)
  of scanRvv:
    when hasCRvv:
      rvvSkipIn(x, start, keys)
    else:
      skipInPlain(x, start, keys)

func skipRangeDispatch[T: byte | char](path: ScanPath; x: openArray[T];
                                       start: int; lo, hi: byte): int {.inline.} =
  case path
  of scanPlain: skipRangePlain(x, start, lo, hi)
  of scanWord8:
    when hasNativeWords:
      swarSkipRange(x, start, lo, hi)
    else:
      skipRangePlain(x, start, lo, hi)
  of scanBlock16:
    when hasMultiX86:
      x86SkipRange16(x, start, lo, hi)
    elif hasCNeon:
      neonSkipRange16(x, start, lo, hi)
    else:
      skipRangePlain(x, start, lo, hi)
  of scanBlock32:
    when hasMultiX86:
      x86SkipRange32(x, start, lo, hi)
    else:
      skipRangePlain(x, start, lo, hi)
  of scanBlock64:
    when hasMultiX86:
      x86SkipRange64(x, start, lo, hi)
    else:
      skipRangePlain(x, start, lo, hi)
  of scanSve:
    when hasCSve:
      sveSkipRange(x, start, lo, hi)
    else:
      skipRangePlain(x, start, lo, hi)
  of scanRvv:
    when hasCRvv:
      rvvSkipRange(x, start, lo, hi)
    else:
      skipRangePlain(x, start, lo, hi)

# --- Out-of-line slow dispatchers (isolates SIMD/SWAR/probe stack frames) ---

func scanUntilSlow[T: byte | char](exec: Execution; x: openArray[T]; i: int;
                                   a, b, below: byte; seen: bool): ByteRun {.noinline.} =
  let path = selectScanPath(exec, system.len(x) - i, scanOpUntil)
  scanUntilDispatch(path, x, i, a, b, below, seen)

func findAnySlow[K: static[int]; T: byte | char](exec: Execution; x: openArray[T];
                                                 i: int; keys: array[K, byte]): int {.noinline.} =
  let path = selectScanPath(exec, system.len(x) - i, scanOpFind)
  findAnyDispatch(path, x, i, keys)

func skipInSlow[K: static[int]; T: byte | char](exec: Execution; x: openArray[T];
                                                i: int; keys: array[K, byte]): int {.noinline.} =
  let path = selectScanPath(exec, system.len(x) - i, scanOpSkip)
  skipInDispatch(path, x, i, keys)

func skipRangeSlow[T: byte | char](exec: Execution; x: openArray[T];
                                   i: int; lo, hi: byte): int {.noinline.} =
  let path = selectScanPath(exec, system.len(x) - i, scanOpSkip)
  skipRangeDispatch(path, x, i, lo, hi)

# --- Single-source shared bodies (used by both production funcs and trace adapters) ---

template runScanUntilPrefix(x, first, a, b, below, onSlow: untyped): untyped =
  # Short indexed prefix before CPU probe; preserve `seen` without re-scanning (§7.3).
  # Empty suffix (`first == n`) has `stopAt == n` and returns `(n, false)` with 0 reads/probes.
  block:
    let n = system.len(x)
    var i = first
    var highBits = 0'u8
    let rem0 = n - i
    let stopAt = if system.`<`(rem0, scanPrefixBytes): n else: i + scanPrefixBytes
    var stopped = false
    while system.`<`(i, stopAt):
      let u = toU8(x[i])
      if system.`==`(u, a) or system.`==`(u, b) or system.`<`(u, below):
        stopped = true
        break
      highBits = highBits or u
      inc i
    let seen = not system.`==`(highBits and 0x80'u8, 0'u8)
    if stopped or system.`==`(i, n):
      (stop: i, nonAscii: seen)
    else:
      onSlow(i, seen)

template runScanUntil(exec, x, first, a, b, below, onRef, onSlow: untyped): untyped =
  block:
    let n = system.len(x)
    if system.`==`(first, n):
      (stop: n, nonAscii: false)
    elif system.`==`(exec, reference):
      onRef(n - first)
      scanUntilPlain(x, first, a, b, below, false)
    else:
      runScanUntilPrefix(x, first, a, b, below, onSlow)

template runFindAnyPrefix(x, first, keys, onSlow: untyped): untyped =
  block:
    let n = system.len(x)
    var i = first
    let rem0 = n - i
    let stopAt = if system.`<`(rem0, scanPrefixBytes): n else: i + scanPrefixBytes
    var hit = -1
    while system.`<`(i, stopAt):
      if byteInKeys(toU8(x[i]), keys):
        hit = i
        break
      inc i
    if system.`<=`(0, hit):
      hit
    elif system.`==`(i, n):
      -1
    else:
      onSlow(i)

template runFindAny(exec, x, first, keys, onRef, onSlow: untyped): untyped =
  block:
    let n = system.len(x)
    if system.`==`(first, n):
      -1
    elif system.`==`(exec, reference):
      onRef(n - first)
      findAnyPlain(x, first, keys)
    else:
      runFindAnyPrefix(x, first, keys, onSlow)

template runSkipInPrefix(x, first, keys, onSlow: untyped): untyped =
  block:
    let n = system.len(x)
    var i = first
    let rem0 = n - i
    let stopAt = if system.`<`(rem0, scanPrefixBytes): n else: i + scanPrefixBytes
    var stopped = false
    while system.`<`(i, stopAt):
      if not byteInKeys(toU8(x[i]), keys):
        stopped = true
        break
      inc i
    if stopped or system.`==`(i, n):
      i
    else:
      onSlow(i)

template runSkipIn(exec, x, first, keys, onRef, onSlow: untyped): untyped =
  block:
    let n = system.len(x)
    if system.`==`(first, n):
      n
    elif system.`==`(exec, reference):
      onRef(n - first)
      skipInPlain(x, first, keys)
    else:
      runSkipInPrefix(x, first, keys, onSlow)

template runSkipRangePrefix(x, first, lo, hi, onSlow: untyped): untyped =
  block:
    let n = system.len(x)
    var i = first
    let rem0 = n - i
    let stopAt = if system.`<`(rem0, scanPrefixBytes): n else: i + scanPrefixBytes
    var stopped = false
    while system.`<`(i, stopAt):
      let u = toU8(x[i])
      if system.`<`(u, lo) or system.`<`(hi, u):
        stopped = true
        break
      inc i
    if stopped or system.`==`(i, n):
      i
    else:
      onSlow(i)

template runSkipRange(exec, x, first, lo, hi, onRef, onSlow: untyped): untyped =
  block:
    let n = system.len(x)
    if system.`==`(first, n):
      n
    elif system.`==`(exec, reference):
      onRef(n - first)
      skipRangePlain(x, first, lo, hi)
    else:
      runSkipRangePrefix(x, first, lo, hi, onSlow)

# --- Production entry points called by simdfony/bytes ---

func scanUntil2OrBelowAutoImpl*[T: byte | char](x: openArray[T]; first: int;
                                                a, b, below: byte): ByteRun {.inline.} =
  template onSlow(i: int; seen: bool): ByteRun = scanUntilSlow(autoSelect, x, i, a, b, below, seen)
  runScanUntilPrefix(x, first, a, b, below, onSlow)

func scanUntil2OrBelowImpl*[T: byte | char](exec: Execution; x: openArray[T];
                                            first: int;
                                            a, b, below: byte): ByteRun {.inline.} =
  template onRef(rem: int) = discard
  template onSlow(i: int; seen: bool): ByteRun = scanUntilSlow(exec, x, i, a, b, below, seen)
  runScanUntil(exec, x, first, a, b, below, onRef, onSlow)

func findAnyByteAutoImpl*[K: static[int]; T: byte | char](x: openArray[T]; first: int;
                                                          keys: array[K, byte]): int {.inline.} =
  when K == 1:
    findByteAutoImpl(x, first, keys[0])
  else:
    template onSlow(i: int): int = findAnySlow(autoSelect, x, i, keys)
    runFindAnyPrefix(x, first, keys, onSlow)

func findAnyByteImpl*[K: static[int]; T: byte | char](exec: Execution; x: openArray[T];
                                                      first: int;
                                                      keys: array[K, byte]): int {.inline.} =
  when K == 1:
    # Reuse single-key search directly without re-dispatching (§7.3)
    findByteImpl(exec, x, first, keys[0])
  else:
    template onRef(rem: int) = discard
    template onSlow(i: int): int = findAnySlow(exec, x, i, keys)
    runFindAny(exec, x, first, keys, onRef, onSlow)

func skipWhileInAutoImpl*[K: static[int]; T: byte | char](x: openArray[T]; first: int;
                                                          keys: array[K, byte]): int {.inline.} =
  template onSlow(i: int): int = skipInSlow(autoSelect, x, i, keys)
  runSkipInPrefix(x, first, keys, onSlow)

func skipWhileInImpl*[K: static[int]; T: byte | char](exec: Execution; x: openArray[T];
                                                      first: int;
                                                      keys: array[K, byte]): int {.inline.} =
  template onRef(rem: int) = discard
  template onSlow(i: int): int = skipInSlow(exec, x, i, keys)
  runSkipIn(exec, x, first, keys, onRef, onSlow)

func skipWhileInRangeAutoImpl*[T: byte | char](x: openArray[T]; first: int;
                                               lo, hi: byte): int {.inline.} =
  template onSlow(i: int): int = skipRangeSlow(autoSelect, x, i, lo, hi)
  runSkipRangePrefix(x, first, lo, hi, onSlow)

func skipWhileInRangeImpl*[T: byte | char](exec: Execution; x: openArray[T];
                                           first: int; lo, hi: byte): int {.inline.} =
  template onRef(rem: int) = discard
  template onSlow(i: int): int = skipRangeSlow(exec, x, i, lo, hi)
  runSkipRange(exec, x, first, lo, hi, onRef, onSlow)

# --- Isolated trace/measurement adapters (-d:simdfonyTracePlan, §6.1) ---
# Expand the exact same `run*` bodies as production so trace tests cannot diverge.

when flagTracePlan:
  proc scanUntilSlowTraced[T: byte | char](t: var PlanTrace; exec: Execution;
                                           x: openArray[T]; i: int;
                                           a, b, below: byte;
                                           seen: bool): ByteRun {.noinline.} =
    let path = selectScanPathTraced(t, exec, system.len(x) - i, scanOpUntil)
    scanUntilDispatch(path, x, i, a, b, below, seen)

  proc findAnySlowTraced[K: static[int]; T: byte | char](t: var PlanTrace; exec: Execution;
                                                         x: openArray[T]; i: int;
                                                         keys: array[K, byte]): int {.noinline.} =
    let path = selectScanPathTraced(t, exec, system.len(x) - i, scanOpFind)
    findAnyDispatch(path, x, i, keys)

  proc skipInSlowTraced[K: static[int]; T: byte | char](t: var PlanTrace; exec: Execution;
                                                        x: openArray[T]; i: int;
                                                        keys: array[K, byte]): int {.noinline.} =
    let path = selectScanPathTraced(t, exec, system.len(x) - i, scanOpSkip)
    skipInDispatch(path, x, i, keys)

  proc skipRangeSlowTraced[T: byte | char](t: var PlanTrace; exec: Execution;
                                           x: openArray[T]; i: int;
                                           lo, hi: byte): int {.noinline.} =
    let path = selectScanPathTraced(t, exec, system.len(x) - i, scanOpSkip)
    skipRangeDispatch(path, x, i, lo, hi)

  proc traceScanUntil2OrBelow*[T: byte | char](t: var PlanTrace; exec: Execution;
                                               x: openArray[T]; first: int;
                                               a, b, below: byte): ByteRun =
    template onRef(rem: int) =
      discard traceScan(t, currentBuild, cpuNone, exec, rem, scanOpUntil)
    template onSlow(i: int; seen: bool): ByteRun =
      scanUntilSlowTraced(t, exec, x, i, a, b, below, seen)
    runScanUntil(exec, x, first, a, b, below, onRef, onSlow)

  proc traceFindAnyByte*[K: static[int]; T: byte | char](t: var PlanTrace; exec: Execution;
                                                         x: openArray[T]; first: int;
                                                         keys: array[K, byte]): int =
    when K == 1:
      traceFindByte(t, exec, x, first, keys[0])
    else:
      template onRef(rem: int) =
        discard traceScan(t, currentBuild, cpuNone, exec, rem, scanOpFind)
      template onSlow(i: int): int = findAnySlowTraced(t, exec, x, i, keys)
      runFindAny(exec, x, first, keys, onRef, onSlow)

  proc traceSkipWhileIn*[K: static[int]; T: byte | char](t: var PlanTrace; exec: Execution;
                                                         x: openArray[T]; first: int;
                                                         keys: array[K, byte]): int =
    template onRef(rem: int) =
      discard traceScan(t, currentBuild, cpuNone, exec, rem, scanOpSkip)
    template onSlow(i: int): int = skipInSlowTraced(t, exec, x, i, keys)
    runSkipIn(exec, x, first, keys, onRef, onSlow)

  proc traceSkipWhileInRange*[T: byte | char](t: var PlanTrace; exec: Execution;
                                              x: openArray[T]; first: int;
                                              lo, hi: byte): int =
    template onRef(rem: int) =
      discard traceScan(t, currentBuild, cpuNone, exec, rem, scanOpSkip)
    template onSlow(i: int): int = skipRangeSlowTraced(t, exec, x, i, lo, hi)
    runSkipRange(exec, x, first, lo, hi, onRef, onSlow)
