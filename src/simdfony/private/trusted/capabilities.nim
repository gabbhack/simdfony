## Hardware and OS permissions for kernels built into this binary, not a
## promise about the width or layout of any individual Pack. No register ABI.
import simdfony/private/accelerate
when scalableKernels: import scalable

const x86Kernels* = defined(amd64) and accelerateBytes

type
  CpuFeature* = enum
    # The first nine bit positions match enum sf_feature in targets.h.
    sse2, ssse3, popcnt, avx2Support, fma, f16c, avx512f, avx512bw, avx512vbmi2,
    neon, sve, rvv
  CpuFeatures* = set[CpuFeature]

when x86Kernels:
  func rawFeatures(): uint32 {.importc: "sf_x86_features", header: "${path}/targets.h".}
when defined(arm64) and accelerateBytes:
  func hasNeon(): cint {.importc: "sf_compact_neon", header: "${path}/compact.h".}

func scalableAvailable*(): bool {.inline.} =
  when scalableKernels: hasVectors()
  else: false

func usableFeatures*(): CpuFeatures {.inline.} =
  result = {}
  when x86Kernels:
    let flags = rawFeatures()
    # Constant tests let the optimizer discard unused bits at each call site.
    template includeFlag(f: CpuFeature) =
      if (flags and (1'u32 shl ord(f))) != 0: result.incl f
    includeFlag(sse2)
    includeFlag(ssse3)
    includeFlag(popcnt)
    includeFlag(avx2Support)
    includeFlag(fma)
    includeFlag(f16c)
    includeFlag(avx512f)
    includeFlag(avx512bw)
    includeFlag(avx512vbmi2)
  elif defined(arm64) and accelerateBytes:
    if hasNeon() != 0: result.incl neon
    if scalableAvailable(): result.incl sve
  elif scalableKernels and defined(riscv64):
    result.incl rvv
