## T2 tests for `facts.nim`, `plan.nim`, and `trusted/probe.{h,nim}` (§6.1–6.3, §9.2 T2, §10.1).
## Tests:
## - Truth tables over build x cpu x exec x len across Scan, Filter, F32, Map
## - Golden invariant: whenever `not needs*Probe`, `choose*` is independent of `cpu`
## - Strict §6.2 rule: ONLY `autoSelect` chooses SVE/RVV (`max512` NEVER chooses SVE/RVV)
## - Probe-count == 0 on empty/reference/short/max128/max256-filter/max512-sve/early-prefix
## - Degradation on restricted ceilings (max128/max256/max512) and missing CPU features
## - Single-bit C <-> Nimony bit mapping fixture + exhaustive x86 CPUID/XCR0 & Arm64 HWCAP decoding
import std/[assertions, syncio]
import simdfony/execution
import simdfony/private/[facts, plan]
import simdfony/private/trusted/probe

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

const
  allFeatures: CpuFacts = {low(Feature) .. high(Feature)}

  buildX86C = BuildFacts(
    arch: archAmd64,
    backend: backendC,
    release: true,
    scalarOnly: false,
    scalableEnabled: false,
    canProbeX86: true,
    canProbeSve: false,
    hasStaticRvv: false,
    hasSse2: true,
    hasNeon: false,
    hasSwar: false,
    hasVbmi2Kernel: true,
  )
  buildX86Native = BuildFacts(
    arch: archAmd64,
    backend: backendNative,
    release: true,
    scalarOnly: false,
    scalableEnabled: false,
    canProbeX86: false,
    canProbeSve: false,
    hasStaticRvv: false,
    hasSse2: false,
    hasNeon: false,
    hasSwar: true,
    hasVbmi2Kernel: false,
  )
  buildArmNeon = BuildFacts(
    arch: archArm64,
    backend: backendC,
    release: true,
    scalarOnly: false,
    scalableEnabled: false,
    canProbeX86: false,
    canProbeSve: false,
    hasStaticRvv: false,
    hasSse2: false,
    hasNeon: true,
    hasSwar: false,
    hasVbmi2Kernel: false,
  )
  buildArmSve = BuildFacts(
    arch: archArm64,
    backend: backendC,
    release: true,
    scalarOnly: false,
    scalableEnabled: true,
    canProbeX86: false,
    canProbeSve: true,
    hasStaticRvv: false,
    hasSse2: false,
    hasNeon: true,
    hasSwar: false,
    hasVbmi2Kernel: false,
  )
  buildRvv = BuildFacts(
    arch: archRiscv64,
    backend: backendC,
    release: true,
    scalarOnly: false,
    scalableEnabled: true,
    canProbeX86: false,
    canProbeSve: false,
    hasStaticRvv: true,
    hasSse2: false,
    hasNeon: false,
    hasSwar: false,
    hasVbmi2Kernel: false,
  )
  buildScalar = BuildFacts(
    arch: archAmd64,
    backend: backendC,
    release: true,
    scalarOnly: true,
    scalableEnabled: false,
    canProbeX86: false,
    canProbeSve: false,
    hasStaticRvv: false,
    hasSse2: false,
    hasNeon: false,
    hasSwar: false,
    hasVbmi2Kernel: false,
  )

  allBuilds =
    [buildX86C, buildX86Native, buildArmNeon, buildArmSve, buildRvv, buildScalar]
  allExecs = [autoSelect, reference, max128, max256, max512]
  testLens = [0, 1, 3, 4, 7, 8, 15, 16, 31, 32, 63, 64, 65, 256, 1025]

proc testGoldenProbeInvariant() =
  ## Whenever `needs*Probe` is false, `choose*` MUST produce identical results for
  ## empty CPU facts and all CPU facts (runtime and tests can never diverge).
  for bIdx in 0 ..< allBuilds.len:
    let b = allBuilds[bIdx]
    for eIdx in 0 ..< allExecs.len:
      let e = allExecs[eIdx]
      for lIdx in 0 ..< testLens.len:
        let n = testLens[lIdx]
        for op in low(ScanOp) .. high(ScanOp):
          if not needsScanProbe(b, e, n, op):
            must(
              chooseScan(b, cpuNone, e, n, op) == chooseScan(b, allFeatures, e, n, op),
              "scan choose diverged when needsScanProbe == false",
            )
        if not needsFilterProbe(b, e, n):
          must(
            chooseFilter(b, cpuNone, e, n) == chooseFilter(b, allFeatures, e, n),
            "filter choose diverged when needsFilterProbe == false",
          )
        for op in low(F32Op) .. high(F32Op):
          if not needsF32Probe(b, e, n, op):
            must(
              chooseF32(b, cpuNone, e, n, op) == chooseF32(b, allFeatures, e, n, op),
              "f32 choose diverged when needsF32Probe == false",
            )
        for pref in [false, true]:
          if not needsMapProbe(b, e, n, pref):
            must(
              chooseMap(b, cpuNone, e, n, pref) == chooseMap(b, allFeatures, e, n, pref),
              "map choose diverged when needsMapProbe == false",
            )

proc testScanFeatureBits() =
  # Include incomplete x86 feature bundles and unrelated bits in the raw probe.
  for mask in 0 .. 1023:
    let bits = uint32(mask) or (1'u32 shl ord(featSve)) or (1'u32 shl 31)
    let cpu = decodeFeatureBits(bits)
    for exec in allExecs:
      for n in [0, 15, 16, 31, 32, 63, 64, 128]:
        must(
          chooseScan(buildX86C, bits, exec, n) == chooseScan(buildX86C, cpu, exec, n),
          "raw x86 scan features diverged",
        )
  for bits in [0'u32, 1'u32 shl ord(featSve)]:
    for exec in allExecs:
      must(
        chooseScan(buildArmSve, bits, exec, 64) ==
          chooseScan(buildArmSve, decodeFeatureBits(bits), exec, 64),
        "raw SVE scan features diverged",
      )

proc testScanTruthTable() =
  # Empty and reference NEVER probe and ALWAYS choose scanPlain
  for bIdx in 0 ..< allBuilds.len:
    let b = allBuilds[bIdx]
    for eIdx in 0 ..< allExecs.len:
      let e = allExecs[eIdx]
      must(not needsScanProbe(b, e, 0), "empty scan must not probe")
      must(
        chooseScan(b, allFeatures, e, 0) == scanPlain, "empty scan must be scanPlain"
      )
    for lIdx in 0 ..< testLens.len:
      let n = testLens[lIdx]
      must(not needsScanProbe(b, reference, n), "reference scan must not probe")
      must(
        chooseScan(b, allFeatures, reference, n) == scanPlain,
        "reference scan must be scanPlain",
      )

  # x86 C baseline: width degradation & VBMI2 NOT required for scanBlock64 (§9.2 T2)
  must(
    chooseScan(buildX86C, cpuAvx512Bw, autoSelect, 64) == scanBlock64,
    "AVX-512BW without VBMI2 must allow scanBlock64",
  )
  must(
    chooseScan(buildX86C, cpuAvx512Bw, max512, 64) == scanBlock64, "max512 + BW -> 64"
  )
  must(
    chooseScan(buildX86C, cpuAvx512Bw, max256, 64) == scanBlock32,
    "max256 caps BW -> 32",
  )
  must(
    chooseScan(buildX86C, cpuAvx512Bw, max128, 64) == scanBlock16,
    "max128 caps BW -> 16",
  )
  must(not needsScanProbe(buildX86C, max128, 1024), "max128 scan needs zero probes")
  must(not needsScanProbe(buildX86C, autoSelect, 31), "len 31 on x86 needs zero probes")
  must(
    chooseScan(buildX86C, cpuAvx512Bw, autoSelect, 31) == scanBlock16, "len 31 -> 16"
  )
  must(
    chooseScan(buildX86C, cpuAvx512Bw, autoSelect, 15) == scanPlain, "len 15 -> plain"
  )
  must(
    chooseScan(buildX86C, cpuAvx512Bw, autoSelect, 32) == scanBlock32,
    "len 32 + BW -> 32",
  )
  must(chooseScan(buildX86C, cpuAvx2, autoSelect, 1024) == scanBlock32, "AVX2 -> 32")
  must(
    chooseScan(buildX86C, cpuSse2, autoSelect, 1024) == scanBlock16,
    "SSE2 degrades -> 16",
  )
  must(
    chooseScan(buildX86C, cpuSse2, max256, 1024) == scanBlock16,
    "max256 on SSE2 degrades -> 16",
  )
  # Incomplete synthetic feature set (BW without POPCNT/AVX2/FMA/AVX512F) must NOT pick AVX-512
  must(
    chooseScan(buildX86C, {featAvx512bw}, autoSelect, 1024) == scanBlock16,
    "partial synthetic featAvx512bw must degrade to scanBlock16",
  )

  # Native amd64 SWAR: zero probes
  must(not needsScanProbe(buildX86Native, autoSelect, 1024), "native SWAR never probes")
  must(
    chooseScan(buildX86Native, cpuNone, autoSelect, 7) == scanPlain,
    "native len 7 -> plain",
  )
  must(
    chooseScan(buildX86Native, cpuNone, autoSelect, 8) == scanWord8,
    "native len 8 -> word8",
  )
  must(
    chooseScan(buildX86Native, cpuNone, max128, 64) == scanWord8,
    "native max128 -> word8",
  )

  # SVE and RVV: ONLY autoSelect permits scalable; max512 NEVER chooses SVE/RVV (§6.2)
  must(needsScanProbe(buildArmSve, autoSelect, 16), "SVE autoSelect len 16 probes")
  must(
    not needsScanProbe(buildArmSve, autoSelect, 15),
    "SVE autoSelect len 15 short -> no probe",
  )
  must(
    chooseScan(buildArmSve, cpuArmSve, autoSelect, 16) == scanSve,
    "SVE autoSelect -> scanSve",
  )
  must(
    chooseScan(buildArmSve, cpuNeon, autoSelect, 64) == scanBlock16,
    "SVE absent -> NEON",
  )
  must(
    not needsScanProbe(buildArmSve, max512, 1024),
    "max512 on SVE build must NOT probe SVE",
  )
  must(
    chooseScan(buildArmSve, cpuArmSve, max512, 1024) == scanBlock16,
    "max512 MUST NOT select SVE even when SVE present",
  )
  must(
    chooseScan(buildArmSve, cpuArmSve, max256, 1024) == scanBlock16, "max256 -> NEON"
  )
  must(
    chooseScan(buildArmSve, cpuArmSve, max128, 1024) == scanBlock16, "max128 -> NEON"
  )

  must(
    not needsScanProbe(buildRvv, autoSelect, 1024),
    "static RVV needs zero runtime probes",
  )
  must(
    chooseScan(buildRvv, cpuRvv, autoSelect, 16) == scanRvv, "RVV autoSelect -> scanRvv"
  )
  must(chooseScan(buildRvv, cpuRvv, autoSelect, 15) == scanPlain, "RVV short -> plain")
  must(
    chooseScan(buildRvv, cpuRvv, max512, 1024) == scanPlain,
    "max512 MUST NOT select RVV even on static RVV build",
  )

  # Scalar build always plain, never probes
  must(
    chooseScan(buildScalar, allFeatures, autoSelect, 1024) == scanPlain,
    "scalar -> plain",
  )

proc testFilterTruthTable() =
  # Zero probes on n<64, reference, max128, max256, non-x86, scalar (§6.2, §7.7, §10.1)
  must(not needsFilterProbe(buildX86C, autoSelect, 0), "filter len 0 no probe")
  must(not needsFilterProbe(buildX86C, autoSelect, 63), "filter len 63 no probe")
  must(not needsFilterProbe(buildX86C, reference, 1024), "filter reference no probe")
  must(not needsFilterProbe(buildX86C, max128, 1024), "filter max128 no probe")
  must(not needsFilterProbe(buildX86C, max256, 1024), "filter max256 no probe")
  must(
    chooseFilter(buildX86C, cpuAvx512Vbmi2, max256, 1024) == filterLinear,
    "filter max256 chooses linear, never VBMI2",
  )
  must(
    chooseFilter(buildX86C, cpuAvx512Vbmi2, max128, 1024) == filterLinear,
    "filter max128 linear",
  )
  must(
    chooseFilter(buildX86C, cpuAvx512Vbmi2, reference, 1024) == filterLinear,
    "filter ref linear",
  )
  must(
    chooseFilter(buildX86C, cpuAvx512Vbmi2, autoSelect, 63) == filterLinear,
    "filter <64 linear",
  )

  # Eligible x86 C: autoSelect & max512 with len >= 64
  must(needsFilterProbe(buildX86C, autoSelect, 64), "filter autoSelect len 64 probes")
  must(needsFilterProbe(buildX86C, max512, 64), "filter max512 len 64 probes")
  must(
    chooseFilter(buildX86C, cpuAvx512Bw, autoSelect, 1024) == filterLinear,
    "BW alone without VBMI2 MUST NOT choose filterVbmi2x64",
  )
  must(
    chooseFilter(buildX86C, {featAvx512vbmi2}, autoSelect, 1024) == filterLinear,
    "bare featAvx512vbmi2 without BW bundle MUST NOT choose filterVbmi2x64",
  )
  must(
    chooseFilter(buildX86C, cpuAvx512Vbmi2, autoSelect, 64) == filterVbmi2x64,
    "autoSelect + VBMI2 + len 64 -> filterVbmi2x64",
  )
  must(
    chooseFilter(buildX86C, cpuAvx512Vbmi2, max512, 64) == filterVbmi2x64,
    "max512 + VBMI2 + len 64 -> filterVbmi2x64",
  )

  # Non-x86 and scalar never probe and always return filterLinear
  for b in [buildX86Native, buildArmNeon, buildArmSve, buildRvv, buildScalar]:
    must(
      not needsFilterProbe(b, autoSelect, 1024), "non-x86/scalar filter never probes"
    )
    must(
      chooseFilter(b, allFeatures, autoSelect, 1024) == filterLinear,
      "non-x86/scalar linear",
    )

proc testF32AndMapTruthTables() =
  # F32: autoSelect vs max512 with SVE/RVV
  must(chooseF32(buildArmSve, cpuArmSve, autoSelect, 4) == f32Sve, "f32 autoSelect SVE")
  must(
    chooseF32(buildArmSve, cpuArmSve, max512, 1024) == f32Block4, "f32 max512 never SVE"
  )
  must(not needsF32Probe(buildArmSve, max512, 1024), "f32 max512 SVE zero probe")
  must(chooseF32(buildRvv, cpuRvv, autoSelect, 4) == f32Rvv, "f32 autoSelect RVV")
  must(chooseF32(buildRvv, cpuRvv, max512, 1024) == f32Plain, "f32 max512 never RVV")

  # F32 x86 C ceilings and lengths
  for op in [f32OpAxpy, f32OpDotFast]:
    must(
      chooseF32(buildX86C, cpuAvx512Bw, autoSelect, 3, op) == f32Plain,
      "f32 len 3 plain",
    )
    must(not needsF32Probe(buildX86C, autoSelect, 7, op), "f32 len 7 zero probe")
    must(
      chooseF32(buildX86C, cpuAvx512Bw, autoSelect, 7, op) == f32Block4,
      "f32 len 7 block4",
    )
    must(
      chooseF32(buildX86C, cpuAvx2 - {featFma}, autoSelect, 64, op) == f32Block8,
      "f32 AVX2 without FMA",
    )
    must(
      chooseF32(buildX86C, cpuAvx512Bw, autoSelect, 8, op) == f32Block8Fma,
      "f32 len 8 block8",
    )
    must(
      chooseF32(buildX86C, cpuAvx512Bw, autoSelect, 16, op) == f32Block16,
      "f32 len 16 block16",
    )
    must(
      chooseF32(buildX86C, cpuAvx512Bw, max256, 64, op) == f32Block8Fma,
      "f32 max256 caps at 8",
    )
    must(
      chooseF32(buildX86C, cpuAvx512Bw, max128, 64, op) == f32Block4,
      "f32 max128 caps at 4",
    )
    must(not needsF32Probe(buildX86C, max128, 64, op), "f32 max128 zero probe")

  # F32 native amd64: both ops select f32Plain with zero probes (§6.3, §10.3.5)
  for op in [f32OpAxpy, f32OpDotFast]:
    for e in allExecs:
      must(not needsF32Probe(buildX86Native, e, 1024, op), "f32 native zero probe")
      must(
        chooseF32(buildX86Native, allFeatures, e, 1024, op) == f32Plain,
        "f32 native amd64 selects f32Plain",
      )

  # Map: autoSelect vs max512 with SVE/RVV, short auto threshold (32), native preferIndexed
  must(chooseMap(buildArmSve, cpuArmSve, autoSelect, 4) == mapSve, "map autoSelect SVE")
  must(
    chooseMap(buildArmSve, cpuArmSve, max512, 1024) == mapFixed4, "map max512 never SVE"
  )
  must(chooseMap(buildRvv, cpuRvv, autoSelect, 4) == mapRvv, "map autoSelect RVV")
  must(chooseMap(buildRvv, cpuRvv, max512, 1024) == mapIndexed, "map max512 never RVV")
  must(not needsMapProbe(buildX86C, autoSelect, 31), "map autoSelect len<32 zero probe")
  must(
    chooseMap(buildX86C, cpuAvx512Bw, autoSelect, 31) == mapFixed4,
    "map autoSelect len 31 -> fixed4",
  )
  must(
    chooseMap(buildX86C, cpuAvx512Bw, autoSelect, 32) == mapFixed16,
    "map autoSelect len 32 -> fixed16",
  )
  must(
    chooseMap(buildX86C, cpuAvx512Bw, max256, 16) == mapFixed8,
    "map max256 len 16 -> fixed8",
  )
  must(
    chooseMap(buildX86Native, cpuNone, autoSelect, 128, preferIndexed = true) ==
      mapIndexed,
    "native preferIndexed -> mapIndexed",
  )
  must(
    chooseMap(buildX86Native, cpuNone, autoSelect, 128, preferIndexed = false) ==
      mapFixed4,
    "native non-indexed -> mapFixed4",
  )

proc testTraceAdapter() =
  when flagTracePlan:
    var t = default(PlanTrace)
    # Zero probes on empty / reference / short / max128 / max256-filter / max512-sve
    must(
      traceScan(t, buildX86C, cpuAvx512Vbmi2, autoSelect, 0) == scanPlain,
      "trace empty scan",
    )
    must(
      traceScan(t, buildX86C, cpuAvx512Vbmi2, reference, 1024) == scanPlain,
      "trace ref scan",
    )
    must(
      traceScan(t, buildX86C, cpuAvx512Vbmi2, autoSelect, 15) == scanPlain,
      "trace short scan",
    )
    must(
      traceScan(t, buildX86C, cpuAvx512Vbmi2, max128, 1024) == scanBlock16,
      "trace max128 scan",
    )
    must(
      traceFilter(t, buildX86C, cpuAvx512Vbmi2, autoSelect, 63) == filterLinear,
      "trace short filter",
    )
    must(
      traceFilter(t, buildX86C, cpuAvx512Vbmi2, max256, 1024) == filterLinear,
      "trace max256 filter",
    )
    must(
      traceScan(t, buildArmSve, cpuArmSve, max512, 1024) == scanBlock16,
      "trace max512 sve",
    )
    must(t.probeCalls == 0, "expected 0 probeCalls across all non-probing paths")

    # Exactly 1 probe when eligible
    must(
      traceFilter(t, buildX86C, cpuAvx512Vbmi2, autoSelect, 64) == filterVbmi2x64,
      "trace vbmi2",
    )
    must(
      t.probeCalls == 1 and t.lastFamily == planFilter and
        t.lastPathId == ord(filterVbmi2x64),
      "expected 1 probeCall for eligible filter",
    )

    must(
      traceScan(t, buildArmSve, cpuArmSve, autoSelect, 64) == scanSve, "trace sve scan"
    )
    must(
      t.probeCalls == 2 and t.lastFamily == planScan and t.lastPathId == ord(scanSve),
      "expected 2nd probeCall for SVE scan",
    )

    t.reset()
    must(t.probeCalls == 0 and t.scanCalls == 0 and t.filterCalls == 0, "trace reset")

proc testSingleBitMappingAndDecoders() =
  # Single-bit Nimony decoder fixture (works on BOTH n and c)
  must(decodeFeatureBits(0'u32) == cpuNone, "0 bits -> empty CpuFacts")
  for f in low(Feature) .. high(Feature):
    let bit = 1'u32 shl ord(f)
    must(
      decodeFeatureBits(bit) == {f}, "single bit mismatch in Nimony decodeFeatureBits"
    )

  when currentBackend == backendC:
    # Exact C <-> Nimony single-bit mapping fixture for EVERY Feature 0..13 (§6.3)
    for f in low(Feature) .. high(Feature):
      let cMask = probeBitMaskC(uint32(ord(f)))
      must(cMask != 0'u32, "C bit mask must be non-zero")
      must(
        decodeFeatureBits(cMask) == {f},
        "C <-> Nimony single-bit mismatch for Feature ord " & $ord(f),
      )
    must(
      probeBitMaskC(uint32(ord(high(Feature)) + 1)) == 0'u32,
      "out-of-range C bit index -> 0",
    )

    # Exhaustive x86 CPUID + XCR0 decoder verification (matches §6.3 & cpuid.c + FP16/VL)
    const
      bitSsse3 = 1'u32 shl 9
      bitFma = 1'u32 shl 12
      bitPopcnt = 1'u32 shl 23
      bitOsxsave = 1'u32 shl 27
      bitAvx = 1'u32 shl 28
      bitF16c = 1'u32 shl 29
      bitAvx2 = 1'u32 shl 5
      bit512f = 1'u32 shl 16
      bit512bw = 1'u32 shl 30
      bit512vl = 1'u32 shl 31
      bitVbmi = 1'u32 shl 1
      bitVbmi2 = 1'u32 shl 6
      bitFp16 = 1'u32 shl 23
      xcrZmm = 0xe6'u64

    let c1Full = bitSsse3 or bitPopcnt or bitOsxsave or bitAvx or bitFma or bitF16c
    let b7Full = bitAvx2 or bit512f or bit512bw or bit512vl
    let base = {featSse2, featSsse3, featPopcnt}
    let mid = base + {featAvx2, featFma, featF16c}
    let wide = mid + {featAvx512f, featAvx512bw}

    must(
      decodeFeatureBits(decodeX86RawC(c1Full, b7Full, 0'u32, 0'u32, xcrZmm)) == wide,
      "wide",
    )
    must(
      decodeFeatureBits(decodeX86RawC(c1Full, b7Full, bitVbmi, 0'u32, xcrZmm)) == wide,
      "VBMI (ECX[1]) must NOT enable VBMI2",
    )
    must(
      decodeFeatureBits(decodeX86RawC(c1Full, b7Full, bitVbmi2, 0'u32, xcrZmm)) ==
        (wide + {featAvx512vbmi2}),
      "VBMI2 (ECX[6]) enables featAvx512vbmi2",
    )
    must(
      decodeFeatureBits(decodeX86RawC(c1Full, b7Full, bitVbmi2, bitFp16, xcrZmm)) ==
        (wide + {featAvx512vbmi2, featAvx512fp16}),
      "VL + FP16 enables featAvx512fp16",
    )
    must(
      decodeFeatureBits(
        decodeX86RawC(c1Full, b7Full and (not bit512vl), bitVbmi2, bitFp16, xcrZmm)
      ) == (wide + {featAvx512vbmi2}),
      "FP16 without AVX512VL must NOT enable featAvx512fp16",
    )
    must(
      decodeFeatureBits(
        decodeX86RawC(c1Full, b7Full and (not bit512bw), bitVbmi2, bitFp16, xcrZmm)
      ) == (mid + {featAvx512f}),
      "without BW, neither VBMI2 nor FP16 enabled",
    )
    must(
      decodeFeatureBits(
        decodeX86RawC(c1Full, b7Full and (not bit512f), bitVbmi2, bitFp16, xcrZmm)
      ) == mid,
      "without AVX512F, capped at mid",
    )
    must(
      decodeFeatureBits(
        decodeX86RawC(c1Full and (not bitFma), b7Full, bitVbmi2, bitFp16, xcrZmm)
      ) == (mid - {featFma}),
      "without FMA, no AVX512",
    )
    must(
      decodeFeatureBits(
        decodeX86RawC(c1Full and (not bitPopcnt), b7Full, bitVbmi2, bitFp16, xcrZmm)
      ) == (mid - {featPopcnt, featAvx2}),
      "without POPCNT, no AVX2 or AVX512",
    )
    must(
      decodeFeatureBits(
        decodeX86RawC(c1Full and (not bitAvx), b7Full, bitVbmi2, bitFp16, xcrZmm)
      ) == base,
      "without AVX, capped at base",
    )
    must(
      decodeFeatureBits(
        decodeX86RawC(c1Full and (not bitOsxsave), b7Full, bitVbmi2, bitFp16, xcrZmm)
      ) == base,
      "without OSXSAVE, capped at base",
    )

    # Drop each required XCR0 bit individually (0x02, 0x04, 0x20, 0x40, 0x80)
    for shift in [1, 2, 5, 6, 7]:
      let mask = 1'u64 shl shift
      let expected = if shift <= 2: base else: mid
      must(
        decodeFeatureBits(
          decodeX86RawC(c1Full, b7Full, bitVbmi2, bitFp16, xcrZmm and (not mask))
        ) == expected,
        "dropping XCR0 bit must gate wide/AVX state",
      )

    # Arm64 HWCAP decoder verification (NEON, ASIMDHP=bit10, SVE=bit22)
    const
      hwcapAsimdhp = 1'u64 shl 10
      hwcapSve = 1'u64 shl 22
    must(
      decodeFeatureBits(decodeArm64RawC(0, hwcapAsimdhp or hwcapSve, 0)) == cpuNone,
      "no neon + allowSve=0 -> empty",
    )
    must(decodeFeatureBits(decodeArm64RawC(1, 0'u64, 1)) == {featNeon}, "neon only")
    must(
      decodeFeatureBits(decodeArm64RawC(1, hwcapAsimdhp, 1)) == {featNeon, featAsimdhp},
      "neon + ASIMDHP",
    )
    must(
      decodeFeatureBits(decodeArm64RawC(1, hwcapSve, 0)) == {featNeon},
      "SVE gated off when allowSve=0",
    )
    must(
      decodeFeatureBits(decodeArm64RawC(1, hwcapAsimdhp or hwcapSve, 1)) ==
        {featNeon, featAsimdhp, featSve},
      "neon + ASIMDHP + SVE",
    )

proc testLiveProbeSanity() =
  let host = probeCpu()
  when currentBackend == backendNative or flagScalar:
    must(host == cpuNone, "native or scalar build probeCpu() must return {}")
  elif currentArch == archAmd64:
    must(featSse2 in host, "x86-64 C build must report featSse2")
    must(
      featNeon notin host and featSve notin host and featRvv notin host,
      "x86-64 probe must not report Arm/RISC-V features",
    )
  elif currentArch == archArm64:
    must(
      featSse2 notin host and featAvx2 notin host and featRvv notin host,
      "arm64 probe must not report x86/RISC-V features",
    )
  elif currentArch == archRiscv64:
    must(
      featSse2 notin host and featNeon notin host and featSve notin host,
      "riscv64 probe must not report x86/Arm features",
    )
    when flagScalable:
      must(featRvv in host, "riscv64 scalable C build must report featRvv")
  else:
    discard host

testGoldenProbeInvariant()
testScanFeatureBits()
testScanTruthTable()
testFilterTruthTable()
testF32AndMapTruthTables()
testTraceAdapter()
testSingleBitMappingAndDecoders()
testLiveProbeSanity()
echo "t2_plans ok (truth tables + golden invariant + SVE/RVV ceiling + single-bit C<->Nimony + decoders)"
