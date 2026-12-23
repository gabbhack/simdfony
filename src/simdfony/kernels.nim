## Statically specialized kernels. Input and output of axpy must be disjoint
## or the same span. For a partially overlapping input take a copy first.
import simdfony/[vectors, concepts]
import simdfony/private/accelerate
when arkhamSse2: import simdfony/private/arkbytes
elif nativeWords: import simdfony/private/wordbytes
when scalableKernels: import simdfony/private/scalable

func scalableBytes*(): int {.inline.} =
  ## Current hardware width in bytes, or zero when scalable kernels are off.
  when scalableKernels:
    if hasVectors() != 0: return vectorBytes()
  0

const nativeVectors = defined(nimNativeBackend) and defined(release) and not defined(simdfonyScalar) and
  (defined(amd64) or defined(arm64))
when nativeVectors:
  import simdfony/private/native

include private/byteloops

func findByte*[M: SearchMask; V: ByteVector[M]](t: typedesc[V]; xs: openArray[byte]; key: byte): int =
  findLoop(t, xs, key, eq)

func countByte*[M: SearchMask; V: ByteVector[M]](t: typedesc[V]; xs: openArray[byte]; key: byte): int =
  countLoop(t, xs, key, eq)

func isAscii*[M: SearchMask; V: ByteVector[M]](t: typedesc[V]; xs: openArray[byte]): bool =
  asciiLoop(t, xs, ge)

func axpy*[V: Float32Vector](t: typedesc[V]; y: var openArray[float32]; x: openArray[float32]; a: float32)
    {.requires: x.len == y.len.} =
  let w = lanes(t)
  let scale = splat(t, a)
  var i = 0
  while i <= x.len - w:
    store(y, i, load(t, y, i) + load(t, x, i) * scale)
    i += w
  while i < x.len:
    y[i] = y[i] + x[i] * a
    inc i

func dot*[V: Float32Vector](t: typedesc[V]; x, y: openArray[float32]): float32
    {.requires: x.len == y.len.} =
  let w = lanes(t)
  var acc = splat(t, 0'f32)
  var i = 0
  while i <= x.len - w:
    acc = acc + load(t, x, i) * load(t, y, i)
    i += w
  result = reduceAdd(acc)
  while i < x.len:
    result += x[i] * y[i]
    inc i

func findByte*(xs: openArray[byte]; key: byte): int =
  when scalableKernels:
    if hasVectors() != 0: return scalableFind(xs, key)
  when arkhamSse2: registerFind(xs, key)
  elif nativeWords: wordFind(xs, key)
  else: findByte(U8s, xs, key)
func countByte*(xs: openArray[byte]; key: byte): int =
  when scalableKernels:
    if hasVectors() != 0: return scalableCount(xs, key)
  when arkhamSse2: registerCount(xs, key)
  elif nativeWords: wordCount(xs, key)
  else: countByte(U8s, xs, key)
func isAscii*(xs: openArray[byte]): bool =
  when scalableKernels:
    if hasVectors() != 0: return scalableAscii(xs)
  when arkhamSse2: registerAscii(xs)
  elif nativeWords: wordAscii(xs)
  else: isAscii(U8s, xs)
func dot*(x, y: openArray[float32]): float32 {.requires: x.len == y.len.} =
  when scalableKernels:
    if hasVectors() != 0: return scalableDot(x, y)
  when nativeVectors: nativeDot(x, y)
  else: dot(F32s, x, y)
func axpy*(y: var openArray[float32]; x: openArray[float32]; a: float32) {.requires: x.len == y.len.} =
  when scalableKernels:
    if hasVectors() != 0:
      scalableAxpy(y, x, a)
      return
  when nativeVectors: nativeAxpy(y, x, a)
  else: axpy(F32s, y, x, a)
