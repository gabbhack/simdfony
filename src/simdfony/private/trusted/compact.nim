## Static-only compaction adapter for Pack[N, T]. Zero runtime CPU probing.
import simdfony/private/lanes
import simdfony/private/trusted/storage

const compactHardware* =
  not defined(nimNativeBackend) and not defined(simdfonyScalar) and
  (defined(amd64) or defined(arm64) or defined(riscv64))

when compactHardware:
  func rawCompactStatic(
    dst, src: ptr byte, count, elemSize: csize_t, bits: uint64
  ): cint {.importc: "sf_compact_static", header: "${path}/compact.h".}

  func compactArray*[N: static[int], T: Lane](
      dst: var array[N, T], src: array[N, T], bits: uint64
  ): bool {.inline.} =
    ## Returns false when no static SIMD path is compiled in for (N, T).
    ## Preserves NaN payloads and signed zeros via bitCopy.
    when N < 1 or N > 64:
      {.error: "compaction requires 1..64 lanes".}
    var input = default(array[N * sizeof(T), byte])
    bitCopy(input, src)
    var output = default(array[N * sizeof(T), byte])
    if rawCompactStatic(
      addr output[0], addr input[0], csize_t(N), csize_t(sizeof(T)), bits
    ) == 0:
      return false
    bitCopy(dst, output)
    true
