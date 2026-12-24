## Only typed arrays cross this boundary. Restrict hardware helpers to the
## exact sizes they implement, and never trust a caller-supplied feature set.
import simdfony/private/[accelerate, lanes]
import simdfony/private/trusted/storage

type
  CpuFeature* = enum
    # The first nine bit positions match enum sf_feature in targets.h.
    sse2, ssse3, popcnt, avx2Support, fma, f16c, avx512f, avx512bw, avx512vbmi2,
    neon, sve, rvv
  CpuFeatures* = set[CpuFeature]

when defined(amd64):
  func rawFeatures(): uint32 {.importc: "sf_x86_features", header: "${path}/targets.h".}
  func shuffle32(dst, src: ptr byte; n: csize_t; bits: uint64)
    {.importc: "sf_compact32", header: "${path}/compact.h".}
  func compressBW(dst, src: ptr byte; size: csize_t; bits: uint64)
    {.importc: "sf_compact_bw", header: "${path}/compact.h".}
  func compressDQ(dst, src: ptr byte; size: csize_t; bits: uint64)
    {.importc: "sf_compact_dq", header: "${path}/compact.h".}
when defined(arm64):
  func hasNeon(): cint {.importc: "sf_compact_neon", header: "${path}/compact.h".}
when defined(amd64) or defined(arm64):
  func shuffle16(dst, src: ptr byte; n: csize_t; bits: uint64)
    {.importc: "sf_compact16", header: "${path}/compact.h".}
when scalableKernels and defined(arm64):
  import simdfony/private/trusted/scalable
  func compactSVE(dst, src: ptr byte; n: csize_t; bits: uint64)
    {.importc: "sf_compact_sve", header: "${path}/scalable.h".}
when scalableKernels and defined(riscv64):
  func compactRVV(dst, src: ptr byte; n: csize_t; bits: uint64)
    {.importc: "sf_compact_rvv", header: "${path}/compact.h".}

func usableFeatures*(): CpuFeatures {.inline.} =
  result = {}
  when defined(amd64):
    let flags = rawFeatures()
    for i in 0 .. ord(avx512vbmi2):
      if (flags and (1'u32 shl i)) != 0: result.incl CpuFeature(i)
  elif defined(arm64):
    if hasNeon() != 0: result.incl neon
    when scalableKernels:
      if hasVectors(): result.incl sve
  elif scalableKernels and defined(riscv64):
    result.incl rvv

func compactArray*[N: static[int]; T: Lane](dst: var array[N, T]; src: array[N, T]; bits: uint64): bool {.inline.} =
  ## Returns false for the portable fallback. Start with zeroes since RVV,
  ## SVE and the shuffle paths may write just a prefix. Bit copies also keep
  ## NaN payloads and signed zeros unchanged for 32/64-bit compaction.
  when N < 1 or N > 64: {.error: "compaction requires 1..64 lanes".}
  when defined(amd64) or (defined(arm64) and scalableKernels):
    let features = usableFeatures()
  var input = default(array[N * sizeof(T), byte])
  bitCopy(input, src)
  var output = default(array[N * sizeof(T), byte])
  when defined(amd64) and N * sizeof(T) == 64 and sizeof(T) >= 4:
    if avx512bw notin features: return false
    compressDQ(addr output[0], addr input[0], csize_t(sizeof(T)), bits)
  elif defined(amd64) and N * sizeof(T) == 64 and sizeof(T) == 2:
    if avx512vbmi2 notin features: return false
    compressBW(addr output[0], addr input[0], 2, bits)
  elif sizeof(T) == 1 and N >= 16 and N mod 16 == 0:
    when defined(amd64):
      when N == 64:
        if avx512vbmi2 in features:
          compressBW(addr output[0], addr input[0], 1, bits)
          bitCopy(dst, output)
          return true
      when N mod 32 == 0:
        if avx2Support in features:
          shuffle32(addr output[0], addr input[0], csize_t(N), bits)
          bitCopy(dst, output)
          return true
      if ssse3 notin features: return false
      shuffle16(addr output[0], addr input[0], csize_t(N), bits)
    elif defined(arm64):
      when scalableKernels:
        if sve in features: compactSVE(addr output[0], addr input[0], csize_t(N), bits)
        else: shuffle16(addr output[0], addr input[0], csize_t(N), bits)
      else: shuffle16(addr output[0], addr input[0], csize_t(N), bits)
    elif scalableKernels and defined(riscv64):
      compactRVV(addr output[0], addr input[0], csize_t(N), bits)
    else: return false
  else: return false
  bitCopy(dst, output)
  true
