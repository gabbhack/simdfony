## Statically specialized kernels. Input and output of axpy must be disjoint
## or the same span. For a partially overlapping input take a copy first.
import simdfony/[vectors, concepts]
import simdfony/private/width
import simdfony/private/accelerate
when arkhamSse2: import simdfony/private/trusted/arkbytes
elif nativeWords: import simdfony/private/trusted/wordbytes
import simdfony/private/trusted/capabilities
when scalableKernels: import simdfony/private/trusted/scalable

func scalableBytes*(): int {.inline.} =
  ## Current hardware width in bytes, or zero when scalable kernels are off.
  when scalableKernels:
    if scalableAvailable(): return vectorBytes()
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
    if scalableAvailable(): return scalableFind(xs, key)
  when arkhamSse2: registerFind(xs, key)
  elif nativeWords: wordFind(xs, key)
  else: findByte(U8s, xs, key)
func countByte*(xs: openArray[byte]; key: byte): int =
  when scalableKernels:
    if scalableAvailable(): return scalableCount(xs, key)
  when arkhamSse2: registerCount(xs, key)
  elif nativeWords: wordCount(xs, key)
  else: countByte(U8s, xs, key)
func isAscii*(xs: openArray[byte]): bool =
  when scalableKernels:
    if scalableAvailable(): return scalableAscii(xs)
  when arkhamSse2: registerAscii(xs)
  elif nativeWords: wordAscii(xs)
  else: isAscii(U8s, xs)
func dot*(x, y: openArray[float32]): float32 {.requires: x.len == y.len.} =
  when scalableKernels:
    if scalableAvailable(): return scalableDot(x, y)
  when nativeVectors: nativeDot(x, y)
  else: dot(F32s, x, y)
func axpy*(y: var openArray[float32]; x: openArray[float32]; a: float32) {.requires: x.len == y.len.} =
  when scalableKernels:
    if scalableAvailable():
      scalableAxpy(y, x, a)
      return
  when nativeVectors: nativeAxpy(y, x, a)
  else: axpy(F32s, y, x, a)

func tryAxpyWithin*(xs: var openArray[float32]; dst, src, n: int; a: float32): bool =
  ## Apply axpy to equal or disjoint ranges of one buffer. Offsets and n
  ## count elements. Check both ends before any addition, slicing or write.
  if n < 0 or n > xs.len or src < 0 or dst < 0: return false
  if src > xs.len - n or dst > xs.len - n: return false
  if n == 0: return true
  if src != dst and src < dst + n and dst < src + n: return false
  axpy(xs.toOpenArray(dst, dst+n-1), xs.toOpenArray(src, src+n-1), a)
  true

# Keep the product separate from addition, including in an FMA-enabled build.
func product32(x, y: float32): float32 {.noinline.} = x * y

func dotOrdered*(x, y: openArray[float32]): float32 {.requires: x.len == y.len.} =
  ## Left fold from +0 with a binary32 rounding after each multiply and add.
  result = 0'f32
  for i in 0 ..< x.len: result = result + product32(x[i], y[i])

func dotWide*(x, y: openArray[float32]): float64 {.requires: x.len == y.len.} =
  ## Widen before multiplying. Every finite binary32 product fits binary64.
  result = 0.0
  for i in 0 ..< x.len: result = result + float64(x[i]) * float64(y[i])
