## One ISA gate for hand-written and plugin-generated dispatchers. The
## plugin binds these names hygienically at host compile time. Evaluate
## the target constant (and emit attributes) only on the client side.
type SimdLevel* = enum
  scalar, simd128, avx2, avx512

const multiX86* = defined(amd64) and not defined(nimNativeBackend) and not defined(simdfonyScalar)
# The attribute itself must keep targets.h reachable, even if an unused
# wrapper (and its call to cpuWidth) is eliminated before generating C.
when multiX86 or defined(nimonyPlugin):
  var midTarget* {.importc: "SF_MID", header: "${path}/targets.h".}: cstring
  var wideTarget* {.importc: "SF_WIDE", header: "${path}/targets.h".}: cstring
when multiX86:
  func cpuWidth(): cint {.importc: "sf_x86_width", header: "${path}/targets.h".}

func detectSimd*(): SimdLevel =
  when multiX86:
    case cpuWidth()
    of 64: avx512
    of 32: avx2
    else: simd128
  elif not defined(simdfonyScalar) and (defined(arm64) or defined(amd64) or
      (defined(riscv64) and defined(simdfonyScalable))): simd128
  else: scalar

# Separate the pure policy from CPU detection. Neither exceeding the ceiling
# nor silently demoting a supported request satisfies this postcondition.
func capLevel*(host, ceiling: SimdLevel): SimdLevel
    {.inline, ensures: result <= host and result <= ceiling and
                        (result >= host or result >= ceiling).} =
  if ceiling < host: return ceiling
  return host

func supported*(ceiling: SimdLevel): SimdLevel {.inline.} =
  capLevel(detectSimd(), ceiling)

# A redeclaration after the forward declaration gives the C compiler the
# target attribute without needing a literal spelling of Nimony's ABI name.
template specialize*(name, target: untyped) {.untyped.} =
  {.emit: ["extern __typeof__(", name, ") ", name, " __attribute__((target(", target, ")));"].}

template choose*(level, one, base, mid, wide: untyped): untyped {.untyped.} =
  case supported(level)
  of scalar: one
  of simd128: base
  of avx2:
    when multiX86: mid
    else: base
  of avx512:
    when multiX86: wide
    else: base
