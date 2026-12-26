## Pure operation-specific execution plan selection (§4.2, §6.1–6.3, §7.3, §7.6, §8.2).
##
## Rules enforced here:
## - Imports ONLY `execution` and `private/facts` (ZERO CPU probing, ZERO trusted imports).
## - Closed per-family path enums (`ScanPath`, `FilterPath`, `F32Path`, `MapPath`).
## - Shared `needs*Probe` predicates ensure runtime and tests never diverge: whenever
##   `needs*Probe` is false, `choose*` is completely independent of `cpu`.
## - Only `autoSelect` may choose SVE/RVV (`max512` NEVER chooses SVE/RVV even at VL <= 512).
## - Short, empty, reference, and low-ceiling paths require zero CPU probes.
import simdfony/execution
import simdfony/private/facts

type
  ScanOp* = enum
    scanOpFind   ## findByte / findAnyByte
    scanOpSkip   ## skipWhileIn / skipWhileInRange
    scanOpUntil  ## scanUntil2OrBelow
    scanOpCount  ## countByte
    scanOpAscii  ## isAscii

  ScanPath* = enum
    scanPlain    ## Portable indexed loop (reference or fallback)
    scanWord8    ## Native little-endian 8-byte SWAR loop
    scanBlock16  ## 16-byte fixed SIMD (SSE2 / NEON) + indexed tail
    scanBlock32  ## 32-byte fixed SIMD (AVX2) + indexed tail
    scanBlock64  ## 64-byte fixed SIMD (AVX-512BW) + indexed tail
    scanSve      ## Arm64 SVE scalable loop (autoSelect only)
    scanRvv      ## RISC-V RVV scalable loop (autoSelect only)

  FilterPath* = enum
    filterLinear    ## Portable indexed loop (finishFilter)
    filterVbmi2x64  ## 64-byte AVX-512 VBMI2 block filter + indexed tail

  F32Op* = enum
    f32OpAxpy
    f32OpDotFast

  F32Path* = enum
    f32Plain     ## Portable indexed loop
    f32Block4    ## 128-bit fixed (4 x float32)
    f32Block8    ## 256-bit fixed (8 x float32, AVX2)
    f32Block16   ## 512-bit fixed (16 x float32, AVX-512F+BW)
    f32Sve       ## Arm64 SVE scalable loop (autoSelect only)
    f32Rvv       ## RISC-V RVV scalable loop (autoSelect only)

  MapPath* = enum
    mapIndexed   ## Indexed loop (reference, short, or native/C indexed)
    mapFixed4    ## 128-bit fixed blocks (4 x float32)
    mapFixed8    ## 256-bit fixed blocks (8 x float32, AVX2)
    mapFixed16   ## 512-bit fixed blocks (16 x float32, AVX-512F+BW)
    mapSve       ## Arm64 SVE scalable loop (autoSelect only)
    mapRvv       ## RISC-V RVV scalable loop (autoSelect only)

  PlanFamily* = enum
    planScan, planFilter, planF32, planMap

const
  # Byte scan thresholds (in bytes)
  scanPrefixBytes* = 16  ## Short indexed prefix before probing on early-exit scans (§7.3)
  scanMinWord* = 8
  scanMin16* = 16
  scanMin32* = 32
  scanMin64* = 64
  scanMinSve* = 16
  scanMinRvv* = 16

  # Byte filter threshold (in bytes)
  filterBlockBytes* = 64

  # Float32 kernel thresholds (in float32 elements)
  f32Min4* = 4
  f32Min8* = 8
  f32Min16* = 16
  f32MinSve* = 4
  f32MinRvv* = 4

  # simdLoop map thresholds (in float32 elements)
  mapMinFixed4* = 4
  mapMinFixed8* = 8
  mapMinFixed16* = 16
  mapShortAuto* = 32

# --- Policy ceiling predicates (§6.2) ---

func allowsScalable*(exec: Execution): bool {.inline.} =
  ## ONLY `autoSelect` permits scalable SVE/RVV paths. `max512` never does.
  exec == autoSelect

func allows256*(exec: Execution): bool {.inline.} =
  exec == autoSelect or exec == max256 or exec == max512

func allows512*(exec: Execution): bool {.inline.} =
  exec == autoSelect or exec == max512

# --- Scan plan (byte scans & searches) ---

func scanPrefixLimit*(exec: Execution; op: ScanOp): int {.inline.} =
  ## Suggested short indexed prefix length before probing/entering wide scan loops (§7.3).
  if exec == reference: return 0
  case op
  of scanOpFind, scanOpSkip, scanOpUntil: scanPrefixBytes
  of scanOpCount, scanOpAscii: 0

func needsScanProbe*(build: BuildFacts; exec: Execution; length: int;
                     op: ScanOp = scanOpFind): bool {.inline.} =
  discard op
  if build.scalarOnly or exec == reference or length <= 0:
    return false
  if build.canProbeSve and allowsScalable(exec) and length >= scanMinSve:
    return true
  if build.canProbeX86:
    if allows512(exec) and length >= scanMin64:
      return true
    if allows256(exec) and length >= scanMin32:
      return true
  false

func chooseScan*(build: BuildFacts; cpu: CpuFacts; exec: Execution; length: int;
                 op: ScanOp = scanOpFind): ScanPath {.inline.} =
  discard op
  if build.scalarOnly or exec == reference or length <= 0:
    return scanPlain
  if allowsScalable(exec):
    if build.canProbeSve and length >= scanMinSve and hasSve(cpu):
      return scanSve
    if build.hasStaticRvv and length >= scanMinRvv:
      return scanRvv
  if build.canProbeX86:
    if allows512(exec) and length >= scanMin64 and hasAvx512Bw(cpu):
      return scanBlock64
    if allows256(exec) and length >= scanMin32 and hasAvx2(cpu):
      return scanBlock32
  if (build.hasSse2 or build.hasNeon) and length >= scanMin16:
    return scanBlock16
  if build.hasSwar and length >= scanMinWord:
    return scanWord8
  scanPlain

# --- Filter plan (keepBytes / removeByte) ---

func needsFilterProbe*(build: BuildFacts; exec: Execution; length: int): bool {.inline.} =
  if build.scalarOnly or not build.hasVbmi2Kernel:
    return false
  if not allows512(exec):
    return false
  length >= filterBlockBytes

func chooseFilter*(build: BuildFacts; cpu: CpuFacts; exec: Execution;
                   length: int): FilterPath {.inline.} =
  if needsFilterProbe(build, exec, length) and hasAvx512Vbmi2(cpu):
    return filterVbmi2x64
  filterLinear

# --- Float32 slice kernel plan (axpy / dotFast) ---

func needsF32Probe*(build: BuildFacts; exec: Execution; length: int;
                    op: F32Op = f32OpAxpy): bool {.inline.} =
  if build.scalarOnly or exec == reference or length <= 0:
    return false
  if build.backend == backendNative:
    return false
  case op
  of f32OpAxpy, f32OpDotFast:
    if build.canProbeSve and allowsScalable(exec) and length >= f32MinSve:
      return true
    if build.canProbeX86:
      if allows512(exec) and length >= f32Min16:
        return true
      if allows256(exec) and length >= f32Min8:
        return true
  false

func chooseF32*(build: BuildFacts; cpu: CpuFacts; exec: Execution; length: int;
                op: F32Op = f32OpAxpy): F32Path {.inline.} =
  if build.scalarOnly or exec == reference or length <= 0:
    return f32Plain
  if build.backend == backendNative:
    # §6.3 & §10.3.5: on native amd64, Shoggoth auto-vectorizes the indexed
    # loop with 2x unrolling (and 2 accumulators for dotFast), outperforming
    # explicit 128-bit Float128 control kernels across 1024..65536 elements.
    case op
    of f32OpAxpy, f32OpDotFast:
      return f32Plain
  case op
  of f32OpAxpy, f32OpDotFast:
    if allowsScalable(exec):
      if build.canProbeSve and length >= f32MinSve and hasSve(cpu):
        return f32Sve
      if build.hasStaticRvv and length >= f32MinRvv:
        return f32Rvv
    if build.canProbeX86:
      if allows512(exec) and length >= f32Min16 and hasAvx512Bw(cpu):
        return f32Block16
      if allows256(exec) and length >= f32Min8 and hasAvx2(cpu):
        return f32Block8
    if (build.hasSse2 or build.hasNeon) and length >= f32Min4:
      return f32Block4
    f32Plain

# --- Map plan (simdLoop) ---

func needsMapProbe*(build: BuildFacts; exec: Execution; length: int;
                    preferIndexed: bool = false): bool {.inline.} =
  if build.scalarOnly or exec == reference or length <= 0:
    return false
  if build.canProbeSve and allowsScalable(exec) and length >= mapMinFixed4:
    return true
  if preferIndexed and build.backend == backendNative:
    return false
  if build.canProbeX86:
    if exec == autoSelect and length < mapShortAuto:
      return false
    if allows512(exec) and length >= mapMinFixed16:
      return true
    if allows256(exec) and length >= mapMinFixed8:
      return true
  false

func chooseMap*(build: BuildFacts; cpu: CpuFacts; exec: Execution; length: int;
                preferIndexed: bool = false): MapPath {.inline.} =
  if build.scalarOnly or exec == reference or length <= 0:
    return mapIndexed
  if allowsScalable(exec):
    if build.canProbeSve and length >= mapMinFixed4 and hasSve(cpu):
      return mapSve
    if build.hasStaticRvv and length >= mapMinFixed4:
      return mapRvv
  if preferIndexed and build.backend == backendNative:
    return mapIndexed
  if build.canProbeX86:
    if exec == autoSelect and length < mapShortAuto:
      if length >= mapMinFixed4 and build.hasSse2: return mapFixed4
      return mapIndexed
    if allows512(exec) and length >= mapMinFixed16 and hasAvx512Bw(cpu):
      return mapFixed16
    if allows256(exec) and length >= mapMinFixed8 and hasAvx2(cpu):
      return mapFixed8
  if (build.hasSse2 or build.hasNeon or
      (build.backend == backendNative and build.arch == archAmd64)) and length >= mapMinFixed4:
    return mapFixed4
  mapIndexed

# --- Isolated trace/measurement adapter (-d:simdfonyTracePlan, §6.1) ---
# Never introduces side effects into public `func` and never forces ISA execution.

when flagTracePlan:
  type PlanTrace* = object
    scanCalls*: int
    filterCalls*: int
    f32Calls*: int
    mapCalls*: int
    probeCalls*: int
    lastFamily*: PlanFamily
    lastPathId*: int

  proc reset*(t: var PlanTrace) =
    t = default(PlanTrace)

  proc traceScan*(t: var PlanTrace; build: BuildFacts; cpu: CpuFacts;
                  exec: Execution; length: int; op: ScanOp = scanOpFind): ScanPath =
    inc t.scanCalls
    var observed: CpuFacts = {}
    if needsScanProbe(build, exec, length, op):
      inc t.probeCalls
      observed = cpu
    result = chooseScan(build, observed, exec, length, op)
    t.lastFamily = planScan
    t.lastPathId = ord(result)

  proc traceFilter*(t: var PlanTrace; build: BuildFacts; cpu: CpuFacts;
                    exec: Execution; length: int): FilterPath =
    inc t.filterCalls
    var observed: CpuFacts = {}
    if needsFilterProbe(build, exec, length):
      inc t.probeCalls
      observed = cpu
    result = chooseFilter(build, observed, exec, length)
    t.lastFamily = planFilter
    t.lastPathId = ord(result)

  proc traceF32*(t: var PlanTrace; build: BuildFacts; cpu: CpuFacts;
                 exec: Execution; length: int; op: F32Op = f32OpAxpy): F32Path =
    inc t.f32Calls
    var observed: CpuFacts = {}
    if needsF32Probe(build, exec, length, op):
      inc t.probeCalls
      observed = cpu
    result = chooseF32(build, observed, exec, length, op)
    t.lastFamily = planF32
    t.lastPathId = ord(result)

  proc traceMap*(t: var PlanTrace; build: BuildFacts; cpu: CpuFacts;
                 exec: Execution; length: int; preferIndexed: bool = false): MapPath =
    inc t.mapCalls
    var observed: CpuFacts = {}
    if needsMapProbe(build, exec, length, preferIndexed):
      inc t.probeCalls
      observed = cpu
    result = chooseMap(build, observed, exec, length, preferIndexed)
    t.lastFamily = planMap
    t.lastPathId = ord(result)
