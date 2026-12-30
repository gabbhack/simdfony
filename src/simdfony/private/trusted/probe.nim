## Base trusted CPU/OS feature probe (§4.2, §6.3).
## Imports ONLY `private/facts` (never `plan`, `execution`, or public algorithms).
## Current scalable vector length (VL) is never cached here.
import simdfony/private/facts

when currentBackend == backendC:
  func rawProbeFeatures(): uint32 {.
    importc: "sf_probe_features", header: "${path}/probe.h"
  .}
  func probeBitMaskC*(
    idx: uint32
  ): uint32 {.importc: "sf_probe_bit_value", header: "${path}/probe.h".}
  func decodeX86RawC*(
    c1, b7, c7, d7: uint32, xcr0: uint64
  ): uint32 {.importc: "sf_decode_x86_features", header: "${path}/probe.h".}
  func decodeArm64RawC*(
    hasNeon: cint, hwcap: uint64, allowSve: cint
  ): uint32 {.importc: "sf_decode_arm64_features", header: "${path}/probe.h".}

func decodeFeatureBits*(bits: uint32): CpuFacts {.inline.} =
  ## Projects raw C bit flags into `CpuFacts` using constant bit tests so
  ## optimizers can fold away unused feature checks at each call site.
  result = {}
  template inclIf(f: Feature) =
    if (bits and (1'u32 shl ord(f))) != 0'u32:
      result.incl f

  inclIf(featSse2)
  inclIf(featSsse3)
  inclIf(featPopcnt)
  inclIf(featAvx2)
  inclIf(featFma)
  inclIf(featF16c)
  inclIf(featAvx512f)
  inclIf(featAvx512bw)
  inclIf(featAvx512vbmi2)
  inclIf(featAvx512fp16)
  inclIf(featNeon)
  inclIf(featAsimdhp)
  inclIf(featSve)
  inclIf(featRvv)

func probeFeatureBits*(): uint32 {.inline.} =
  ## Reads atomically cached host CPU/OS features on C non-scalar builds.
  ## Returns zero with no hardware probing on native or `-d:simdfonyScalar` builds.
  when currentBackend == backendC and not flagScalar:
    rawProbeFeatures()
  else:
    0'u32

func probeCpu*(): CpuFacts {.inline.} =
  decodeFeatureBits(probeFeatureBits())
