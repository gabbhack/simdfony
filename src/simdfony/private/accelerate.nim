## Only the C backend can include intrinsics from system headers. The arrays
## never cross a public ABI as vector registers. Raw helpers are internal.
const accelerateBytes* = not defined(simdfonyScalar) and not defined(nimNativeBackend) and
  (defined(amd64) or defined(arm64) or defined(simdfonyWasm))
when accelerateBytes:
  func compareBytes*(a, b: ptr byte; n: int; ge: cint): uint64
    {.importc: "sf_compare", header: "${path}/bytes.h".}

const nativeWords* = defined(nimNativeBackend) and not defined(simdfonyScalar) and
  (defined(amd64) or defined(arm64))

const scalableKernels* = defined(simdfonyScalable) and not defined(simdfonyScalar)
when scalableKernels and (defined(nimNativeBackend) or not (defined(arm64) or defined(riscv64))):
  {.error: "simdfonyScalable requires the C backend targeting arm64 or riscv64".}

const arkhamSse2* = defined(simdfonyArkhamSse2) and not defined(simdfonyScalar)
when arkhamSse2 and not (nativeWords and defined(amd64)):
  {.error: "simdfonyArkhamSse2 requires the patched native amd64 backend".}
