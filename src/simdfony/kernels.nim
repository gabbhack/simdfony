## Statically specialized kernels. Input and output of axpy must be disjoint
## or the same span. For a partially overlapping input take a copy first.
import simdfony/[vectors, concepts]
const nativeVectors = defined(nimNativeBackend) and defined(release) and not defined(simdfonyScalar) and
  (defined(amd64) or defined(arm64))
when nativeVectors:
  import simdfony/private/native

func findByte*[M: SearchMask; V: ByteVector[M]](t: typedesc[V]; xs: openArray[byte]; key: byte): int =
  ## Return the first matching zero-based index, or -1.
  let w = lanes(t)
  let needle = splat(t, key)
  var i = 0
  while i <= xs.len - w:
    let j = firstTrue(eq(load(t, xs, i), needle))
    if j >= 0: return i + j
    i += w
  while i < xs.len:
    if xs[i] == key: return i
    inc i
  return -1

func countByte*[M: SearchMask; V: ByteVector[M]](t: typedesc[V]; xs: openArray[byte]; key: byte): int =
  let w = lanes(t)
  let needle = splat(t, key)
  result = 0
  var i = 0
  while i <= xs.len - w:
    result += countTrue(eq(load(t, xs, i), needle))
    i += w
  while i < xs.len:
    if xs[i] == key: inc result
    inc i

func isAscii*[M: SearchMask; V: ByteVector[M]](t: typedesc[V]; xs: openArray[byte]): bool =
  let w = lanes(t)
  let limit = splat(t, 128'u8)
  var i = 0
  while i <= xs.len - w:
    if any(ge(load(t, xs, i), limit)): return false
    i += w
  while i < xs.len:
    if xs[i] >= 128: return false
    inc i
  return true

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

func findByte*(xs: openArray[byte]; key: byte): int = findByte(U8s, xs, key)
func countByte*(xs: openArray[byte]; key: byte): int = countByte(U8s, xs, key)
func isAscii*(xs: openArray[byte]): bool = isAscii(U8s, xs)
func dot*(x, y: openArray[float32]): float32 {.requires: x.len == y.len.} =
  when nativeVectors: nativeDot(x, y)
  else: dot(F32s, x, y)
func axpy*(y: var openArray[float32]; x: openArray[float32]; a: float32) {.requires: x.len == y.len.} =
  when nativeVectors: nativeAxpy(y, x, a)
  else: axpy(F32s, y, x, a)
