## Pure hardware/build facts representation and compile-time configuration constants (§6.1–6.3).
## ZERO CPU probing and ZERO C header or trusted imports belong here.

type
  Feature* = enum
    # Bit positions 0..13 MUST stay in exact 1-to-1 sync with `enum sf_probe_bit` in `trusted/probe.h`.
    featSse2 # 0: x86-64 baseline SSE2
    featSsse3 # 1: x86-64 SSSE3
    featPopcnt # 2: x86-64 POPCNT
    featAvx2 # 3: x86-64 OSXSAVE + AVX + XCR0[1:2] + POPCNT + AVX2
    featFma # 4: x86-64 OSXSAVE + AVX + XCR0[1:2] + FMA
    featF16c # 5: x86-64 OSXSAVE + AVX + XCR0[1:2] + F16C
    featAvx512f # 6: x86-64 AVX2 bundle + XCR0[5:7] + FMA + AVX512F
    featAvx512bw # 7: x86-64 AVX512F bundle + AVX512BW
    featAvx512vbmi2 # 8: x86-64 AVX512BW bundle + CPUID.7.0:ECX[6] (VBMI2, not VBMI)
    featAvx512fp16 # 9: x86-64 AVX512BW bundle + AVX512VL + CPUID.7.0:EDX[23] (FP16)
    featNeon # 10: arm64 NEON
    featAsimdhp # 11: arm64 Linux HWCAP_ASIMDHP (FP16 arithmetic)
    featSve # 12: arm64 Linux HWCAP_SVE (scalable vectors; VL is never cached)
    featRvv # 13: riscv64 V extension with ELEN_FP >= 32

  CpuFacts* = set[Feature]

  TargetArch* = enum
    archOther
    archAmd64
    archArm64
    archRiscv64

  BackendKind* = enum
    backendC
    backendNative

  BuildFacts* = object
    arch*: TargetArch
    backend*: BackendKind
    release*: bool
    scalarOnly*: bool ## -d:simdfonyScalar
    scalableEnabled*: bool ## -d:simdfonyScalable
    canProbeX86*: bool ## C amd64 multi-target kernels compiled in
    canProbeSve*: bool ## C arm64 Linux SVE kernels compiled in
    hasStaticRvv*: bool ## C riscv64 static RVV kernels compiled in
    hasSse2*: bool ## C amd64 baseline SSE2 compiled in
    hasNeon*: bool ## C arm64 baseline NEON compiled in
    hasSwar*: bool ## Native little-endian 64-bit word scan compiled in
    hasVbmi2Kernel*: bool ## C amd64 VBMI2 byte filter kernel compiled in

# --- Compile-time flags (§6.3) ---

const
  flagScalar* = defined(simdfonyScalar)
  flagScalable* = defined(simdfonyScalable)
  flagTracePlan* = defined(simdfonyTracePlan)
  flagNativeBackend* = defined(nimNativeBackend)
  flagRelease* = defined(release)

  # Experimental forced loop-plan and tail flags (mutually exclusive)
  flagLoopScalar* = defined(simdfonyLoopScalar)
  flagLoopArray* = defined(simdfonyLoopArray)
  flagLoopFixed* = defined(simdfonyLoopFixed)
  flagLoopScalable* = defined(simdfonyLoopScalable)
  flagScalarTail* = defined(simdfonyScalarTail)
  flagPaddedTail* = defined(simdfonyPaddedTail)

when not defined(nimonyPlugin):
  when flagScalar and
      (flagScalable or flagLoopArray or flagLoopFixed or flagLoopScalable):
    {.
      error:
        "Simdfony: simdfonyScalar conflicts with simdfonyScalable and non-scalar loop plans"
    .}
  elif flagScalable and (flagNativeBackend or not (defined(arm64) or defined(riscv64))):
    {.error: "simdfonyScalable requires the C backend targeting arm64 or riscv64".}
  elif flagScalable and defined(arm64) and not defined(linux):
    {.error: "simdfonyScalable requires Linux on arm64".}
  elif flagLoopScalable and not flagScalable:
    {.error: "Simdfony: simdfonyLoopScalable requires simdfonyScalable".}
  when flagScalarTail and flagPaddedTail:
    {.
      error:
        "Simdfony: select at most one tail flag (simdfonyScalarTail, simdfonyPaddedTail)"
    .}
  when int(flagLoopScalar) + int(flagLoopArray) + int(flagLoopFixed) +
      int(flagLoopScalable) > 1:
    {.error: "Simdfony: select at most one loop plan flag".}

const
  currentArch*: TargetArch =
    when defined(amd64):
      archAmd64
    elif defined(arm64):
      archArm64
    elif defined(riscv64):
      archRiscv64
    else:
      archOther

  currentBackend*: BackendKind = when flagNativeBackend: backendNative else: backendC

  hasMultiX86* =
    (currentArch == archAmd64) and (currentBackend == backendC) and (not flagScalar)
  hasCNeon* =
    (currentArch == archArm64) and (currentBackend == backendC) and (not flagScalar)
  hasCSve* =
    (currentArch == archArm64) and (currentBackend == backendC) and defined(linux) and
    flagScalable
  hasCRvv* =
    (currentArch == archRiscv64) and (currentBackend == backendC) and flagScalable
  hasNativeWords* =
    (currentBackend == backendNative) and (not flagScalar) and defined(littleEndian) and
    not defined(bigEndian) and (currentArch == archAmd64 or currentArch == archArm64)

  currentBuild*: BuildFacts = BuildFacts(
    arch: currentArch,
    backend: currentBackend,
    release: flagRelease,
    scalarOnly: flagScalar,
    scalableEnabled: flagScalable,
    canProbeX86: hasMultiX86,
    canProbeSve: hasCSve,
    hasStaticRvv: hasCRvv,
    hasSse2: hasMultiX86,
    hasNeon: hasCNeon,
    hasSwar: hasNativeWords,
    hasVbmi2Kernel: hasMultiX86,
  )

# --- Canonical CPU profile constants (for readable tests and fixtures) ---

const
  cpuNone*: CpuFacts = {}
  cpuSse2*: CpuFacts = {featSse2}
  cpuSsse3*: CpuFacts = {featSse2, featSsse3}
  cpuAvx2*: CpuFacts = {featSse2, featSsse3, featPopcnt, featAvx2, featFma, featF16c}
  cpuAvx512F*: CpuFacts = cpuAvx2 + {featAvx512f}
  cpuAvx512Bw*: CpuFacts = cpuAvx512F + {featAvx512bw}
  cpuAvx512Vbmi2*: CpuFacts = cpuAvx512Bw + {featAvx512vbmi2}
  cpuAvx512Full*: CpuFacts = cpuAvx512Vbmi2 + {featAvx512fp16}
  cpuNeon*: CpuFacts = {featNeon}
  cpuArmFp16*: CpuFacts = {featNeon, featAsimdhp}
  cpuArmSve*: CpuFacts = {featNeon, featSve}
  cpuRvv*: CpuFacts = {featRvv}

# --- Pure compatibility predicates (§6.1, §6.3) ---

func hasSsse3*(cpu: CpuFacts): bool {.inline.} =
  featSsse3 in cpu

# The scan planner can test the cached bits directly, without rebuilding a set.
func hasFeature[C: CpuFacts | uint32](cpu: C, f: Feature): bool {.inline.} =
  when C is uint32:
    (uint32(cpu) and (1'u32 shl ord(f))) != 0'u32
  else:
    f in CpuFacts(cpu)

func hasAvx2*[C: CpuFacts | uint32](cpu: C): bool {.inline.} =
  hasFeature(cpu, featPopcnt) and hasFeature(cpu, featAvx2)

func hasF16c*(cpu: CpuFacts): bool {.inline.} =
  featF16c in cpu

func hasAvx512F*[C: CpuFacts | uint32](cpu: C): bool {.inline.} =
  hasAvx2(cpu) and hasFeature(cpu, featFma) and hasFeature(cpu, featAvx512f)

func hasAvx512Bw*[C: CpuFacts | uint32](cpu: C): bool {.inline.} =
  hasAvx512F(cpu) and hasFeature(cpu, featAvx512bw)

func hasAvx512Vbmi2*(cpu: CpuFacts): bool {.inline.} =
  hasAvx512Bw(cpu) and featAvx512vbmi2 in cpu

func hasAvx512Fp16*(cpu: CpuFacts): bool {.inline.} =
  hasAvx512Bw(cpu) and featAvx512fp16 in cpu

func hasNeon*(cpu: CpuFacts): bool {.inline.} =
  featNeon in cpu

func hasAsimdhp*(cpu: CpuFacts): bool {.inline.} =
  featNeon in cpu and featAsimdhp in cpu

func hasSve*[C: CpuFacts | uint32](cpu: C): bool {.inline.} =
  hasFeature(cpu, featSve)

func hasRvv*(cpu: CpuFacts): bool {.inline.} =
  featRvv in cpu
