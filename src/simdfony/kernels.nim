## Statically specialized kernels. Input and output of axpy must be disjoint
## or the same span. For a partially overlapping input take a copy first.
import simdfony/[vectors, concepts]
import simdfony/private/accelerate
when arkhamSse2: import simdfony/private/trusted/arkbytes
elif nativeWords: import simdfony/private/trusted/wordbytes
when scalableKernels: import simdfony/private/trusted/scalable

func scalableBytes*(): int {.inline.} =
  ## Current hardware width in bytes, or zero when scalable kernels are off.
  when scalableKernels:
    if hasVectors(): return vectorBytes()
  0

const nativeVectors = defined(nimNativeBackend) and defined(release) and not defined(simdfonyScalar) and
  (defined(amd64) or defined(arm64))
when nativeVectors:
  import simdfony/private/trusted/native

include private/byteloops

func findByte*[M: FirstMatchMask; V: ByteEquality[M]](t: typedesc[V]; xs: openArray[byte]; key: byte): int =
  findLoop(t, xs, key, eq)

func countByte*[M: CountMask; V: ByteEquality[M]](t: typedesc[V]; xs: openArray[byte]; key: byte): int =
  countLoop(t, xs, key, eq)

func isAscii*[M: AnyMask; V: ByteThreshold[M]](t: typedesc[V]; xs: openArray[byte]): bool =
  asciiLoop(t, xs, ge)

include private/numericloops

func axpy*[V: AxpyVector](t: typedesc[V]; y: var openArray[float32]; x: openArray[float32]; a: float32)
    {.requires: x.len == y.len.} =
  axpyLoop(t, y, x, a)

func dot*[V: DotVector](t: typedesc[V]; x, y: openArray[float32]): float32
    {.requires: x.len == y.len.} =
  dotLoop(t, x, y)

func findByte*(xs: openArray[byte]; key: byte): int =
  when scalableKernels:
    if hasVectors(): return scalableFind(xs, key)
  when arkhamSse2: registerFind(xs, key)
  elif nativeWords: wordFind(xs, key)
  else: findByte(U8s, xs, key)
func countByte*(xs: openArray[byte]; key: byte): int =
  when scalableKernels:
    if hasVectors(): return scalableCount(xs, key)
  when arkhamSse2: registerCount(xs, key)
  elif nativeWords: wordCount(xs, key)
  else: countByte(U8s, xs, key)
func isAscii*(xs: openArray[byte]): bool =
  when scalableKernels:
    if hasVectors(): return scalableAscii(xs)
  when arkhamSse2: registerAscii(xs)
  elif nativeWords: wordAscii(xs)
  else: isAscii(U8s, xs)
func dot*(x, y: openArray[float32]): float32 {.requires: x.len == y.len.} =
  when scalableKernels:
    if hasVectors(): return scalableDot(x, y)
  when nativeVectors: nativeDot(x, y)
  else: dot(F32s, x, y)
func axpy*(y: var openArray[float32]; x: openArray[float32]; a: float32) {.requires: x.len == y.len.} =
  when scalableKernels:
    if hasVectors():
      scalableAxpy(y, x, a)
      return
  when nativeVectors: nativeAxpy(y, x, a)
  else: axpy(F32s, y, x, a)
