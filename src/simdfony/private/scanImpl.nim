## Portable reference implementations and plan-driven dispatch for text/JSON
## byte boundary scans: `scanUntil2OrBelow`, `findAnyByte`, `skipWhileIn`,
## `skipWhileInRange` (T3a, §7.1–7.3).
## Callers (`simdfony/bytes`) validate `first`, `lo <= hi`, and `1 <= K <= 8` once before entry.
import simdfony/execution
import simdfony/byteTypes
import simdfony/private/facts
import simdfony/private/plan
import simdfony/private/trusted/probe
import simdfony/private/trusted/bytescan
import simdfony/private/bytesImpl

when sizeof(char) != 1:
  {.error: "Simdfony requires 1-byte char".}

# --- Portable indexed reference loops (zero CPU probe) ---

func scanUntilPlain*[T: byte | char](x: openArray[T]; first: int;
                                     a, b, below: byte;
                                     initSeen: bool = false): ByteRun =
  let n = system.len(x)
  var i = first
  var seen = initSeen
  while system.`<`(i, n):
    let u = toU8(x[i])
    if system.`==`(u, a) or system.`==`(u, b) or system.`<`(u, below):
      return (stop: i, nonAscii: seen)
    if system.`<=`(128'u8, u):
      seen = true
    inc i
  (stop: n, nonAscii: seen)

func findAnyPlain*[K: static[int]; T: byte | char](x: openArray[T]; first: int;
                                                   keys: array[K, byte]): int =
  let n = system.len(x)
  var i = first
  while system.`<`(i, n):
    let u = toU8(x[i])
    var j = 0
    while system.`<`(j, K):
      if system.`==`(u, keys[j]): return i
      inc j
    inc i
  -1

func skipInPlain*[K: static[int]; T: byte | char](x: openArray[T]; first: int;
                                                  keys: array[K, byte]): int =
  let n = system.len(x)
  var i = first
  while system.`<`(i, n):
    let u = toU8(x[i])
    var matched = false
    var j = 0
    while system.`<`(j, K):
      if system.`==`(u, keys[j]):
        matched = true
        break
      inc j
    if not matched: return i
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

# --- Entry points called by simdfony/bytes ---

func scanUntil2OrBelowImpl*[T: byte | char](exec: Execution; x: openArray[T];
                                            first: int;
                                            a, b, below: byte): ByteRun =
  let n = system.len(x)
  if system.`==`(first, n): return (stop: n, nonAscii: false)
  if system.`==`(exec, reference): return scanUntilPlain(x, first, a, b, below, false)
  # Short indexed prefix before CPU probe; preserve `seen` and never re-scan (§7.3)
  let prefixLim = scanPrefixLimit(exec, scanOpUntil)
  var i = first
  var seen = false
  if system.`<`(0, prefixLim):
    let rem0 = n - i
    let stopAt = if system.`<`(rem0, prefixLim): n else: i + prefixLim
    while system.`<`(i, stopAt):
      let u = toU8(x[i])
      if system.`==`(u, a) or system.`==`(u, b) or system.`<`(u, below):
        return (stop: i, nonAscii: seen)
      if system.`<=`(128'u8, u):
        seen = true
      inc i
    if system.`==`(i, n): return (stop: n, nonAscii: seen)
  let path = selectScanPath(exec, n - i, scanOpUntil)
  scanUntilDispatch(path, x, i, a, b, below, seen)

func findAnyByteImpl*[K: static[int]; T: byte | char](exec: Execution; x: openArray[T];
                                                      first: int;
                                                      keys: array[K, byte]): int =
  when K == 1:
    # Reuse single-key search directly without re-dispatching (§7.3)
    findByteImpl(exec, x, first, keys[0])
  else:
    let n = system.len(x)
    if system.`==`(first, n): return -1
    if system.`==`(exec, reference): return findAnyPlain(x, first, keys)
    let prefixLim = scanPrefixLimit(exec, scanOpFind)
    var i = first
    if system.`<`(0, prefixLim):
      let rem0 = n - i
      let stopAt = if system.`<`(rem0, prefixLim): n else: i + prefixLim
      while system.`<`(i, stopAt):
        let u = toU8(x[i])
        var j = 0
        while system.`<`(j, K):
          if system.`==`(u, keys[j]): return i
          inc j
        inc i
      if system.`==`(i, n): return -1
    let path = selectScanPath(exec, n - i, scanOpFind)
    findAnyDispatch(path, x, i, keys)

func skipWhileInImpl*[K: static[int]; T: byte | char](exec: Execution; x: openArray[T];
                                                      first: int;
                                                      keys: array[K, byte]): int =
  let n = system.len(x)
  if system.`==`(first, n): return n
  if system.`==`(exec, reference): return skipInPlain(x, first, keys)
  let prefixLim = scanPrefixLimit(exec, scanOpSkip)
  var i = first
  if system.`<`(0, prefixLim):
    let rem0 = n - i
    let stopAt = if system.`<`(rem0, prefixLim): n else: i + prefixLim
    while system.`<`(i, stopAt):
      let u = toU8(x[i])
      var matched = false
      var j = 0
      while system.`<`(j, K):
        if system.`==`(u, keys[j]):
          matched = true
          break
        inc j
      if not matched: return i
      inc i
    if system.`==`(i, n): return n
  let path = selectScanPath(exec, n - i, scanOpSkip)
  skipInDispatch(path, x, i, keys)

func skipWhileInRangeImpl*[T: byte | char](exec: Execution; x: openArray[T];
                                           first: int; lo, hi: byte): int =
  let n = system.len(x)
  if system.`==`(first, n): return n
  if system.`==`(exec, reference): return skipRangePlain(x, first, lo, hi)
  let prefixLim = scanPrefixLimit(exec, scanOpSkip)
  var i = first
  if system.`<`(0, prefixLim):
    let rem0 = n - i
    let stopAt = if system.`<`(rem0, prefixLim): n else: i + prefixLim
    while system.`<`(i, stopAt):
      let u = toU8(x[i])
      if system.`<`(u, lo) or system.`<`(hi, u): return i
      inc i
    if system.`==`(i, n): return n
  let path = selectScanPath(exec, n - i, scanOpSkip)
  skipRangeDispatch(path, x, i, lo, hi)

# --- Isolated trace/measurement adapters (-d:simdfonyTracePlan, §6.1) ---

when flagTracePlan:
  proc traceScanUntil2OrBelow*[T: byte | char](t: var PlanTrace; exec: Execution;
                                               x: openArray[T]; first: int;
                                               a, b, below: byte): ByteRun =
    let n = system.len(x)
    if system.`==`(first, n): return (stop: n, nonAscii: false)
    if system.`==`(exec, reference):
      discard traceScan(t, currentBuild, cpuNone, exec, n - first, scanOpUntil)
      return scanUntilPlain(x, first, a, b, below, false)
    let prefixLim = scanPrefixLimit(exec, scanOpUntil)
    var i = first
    var seen = false
    if system.`<`(0, prefixLim):
      let rem0 = n - i
      let stopAt = if system.`<`(rem0, prefixLim): n else: i + prefixLim
      while system.`<`(i, stopAt):
        let u = toU8(x[i])
        if system.`==`(u, a) or system.`==`(u, b) or system.`<`(u, below):
          return (stop: i, nonAscii: seen)
        if system.`<=`(128'u8, u):
          seen = true
        inc i
      if system.`==`(i, n): return (stop: n, nonAscii: seen)
    let rem = n - i
    let cpu = if needsScanProbe(currentBuild, exec, rem, scanOpUntil): probeCpu() else: cpuNone
    let path = traceScan(t, currentBuild, cpu, exec, rem, scanOpUntil)
    scanUntilDispatch(path, x, i, a, b, below, seen)

  proc traceFindAnyByte*[K: static[int]; T: byte | char](t: var PlanTrace; exec: Execution;
                                                         x: openArray[T]; first: int;
                                                         keys: array[K, byte]): int =
    when K == 1:
      traceFindByte(t, exec, x, first, keys[0])
    else:
      let n = system.len(x)
      if system.`==`(first, n): return -1
      if system.`==`(exec, reference):
        discard traceScan(t, currentBuild, cpuNone, exec, n - first, scanOpFind)
        return findAnyPlain(x, first, keys)
      let prefixLim = scanPrefixLimit(exec, scanOpFind)
      var i = first
      if system.`<`(0, prefixLim):
        let rem0 = n - i
        let stopAt = if system.`<`(rem0, prefixLim): n else: i + prefixLim
        while system.`<`(i, stopAt):
          let u = toU8(x[i])
          var j = 0
          while system.`<`(j, K):
            if system.`==`(u, keys[j]): return i
            inc j
          inc i
        if system.`==`(i, n): return -1
      let rem = n - i
      let cpu = if needsScanProbe(currentBuild, exec, rem, scanOpFind): probeCpu() else: cpuNone
      let path = traceScan(t, currentBuild, cpu, exec, rem, scanOpFind)
      findAnyDispatch(path, x, i, keys)

  proc traceSkipWhileIn*[K: static[int]; T: byte | char](t: var PlanTrace; exec: Execution;
                                                         x: openArray[T]; first: int;
                                                         keys: array[K, byte]): int =
    let n = system.len(x)
    if system.`==`(first, n): return n
    if system.`==`(exec, reference):
      discard traceScan(t, currentBuild, cpuNone, exec, n - first, scanOpSkip)
      return skipInPlain(x, first, keys)
    let prefixLim = scanPrefixLimit(exec, scanOpSkip)
    var i = first
    if system.`<`(0, prefixLim):
      let rem0 = n - i
      let stopAt = if system.`<`(rem0, prefixLim): n else: i + prefixLim
      while system.`<`(i, stopAt):
        let u = toU8(x[i])
        var matched = false
        var j = 0
        while system.`<`(j, K):
          if system.`==`(u, keys[j]):
            matched = true
            break
          inc j
        if not matched: return i
        inc i
      if system.`==`(i, n): return n
    let rem = n - i
    let cpu = if needsScanProbe(currentBuild, exec, rem, scanOpSkip): probeCpu() else: cpuNone
    let path = traceScan(t, currentBuild, cpu, exec, rem, scanOpSkip)
    skipInDispatch(path, x, i, keys)

  proc traceSkipWhileInRange*[T: byte | char](t: var PlanTrace; exec: Execution;
                                              x: openArray[T]; first: int;
                                              lo, hi: byte): int =
    let n = system.len(x)
    if system.`==`(first, n): return n
    if system.`==`(exec, reference):
      discard traceScan(t, currentBuild, cpuNone, exec, n - first, scanOpSkip)
      return skipRangePlain(x, first, lo, hi)
    let prefixLim = scanPrefixLimit(exec, scanOpSkip)
    var i = first
    if system.`<`(0, prefixLim):
      let rem0 = n - i
      let stopAt = if system.`<`(rem0, prefixLim): n else: i + prefixLim
      while system.`<`(i, stopAt):
        let u = toU8(x[i])
        if system.`<`(u, lo) or system.`<`(hi, u): return i
        inc i
      if system.`==`(i, n): return n
    let rem = n - i
    let cpu = if needsScanProbe(currentBuild, exec, rem, scanOpSkip): probeCpu() else: cpuNone
    let path = traceScan(t, currentBuild, cpu, exec, rem, scanOpSkip)
    skipRangeDispatch(path, x, i, lo, hi)
