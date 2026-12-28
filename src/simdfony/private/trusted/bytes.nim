## Static-only C byte-comparison helper for Pack[N, byte]. Zero runtime CPU probe.
const accelerateBytes* =
  not defined(simdfonyScalar) and not defined(nimNativeBackend) and
  (defined(amd64) or defined(arm64) or defined(simdfonyWasm))

when accelerateBytes:
  func rawCompare(
    a, b: ptr byte, n: csize_t, ge: cint
  ): uint64 {.importc: "sf_compare", header: "${path}/bytes.h".}
  func compareBytes*[N: static[int]](
      a, b: array[N, byte], ge: bool
  ): uint64 {.inline.} =
    when N < 1 or N > 64:
      {.error: "byte mask requires 1..64 lanes".}
    rawCompare(addr a[0], addr b[0], csize_t(N), cint(ge))
