## Narrow structural concepts and five fixed-width kernels for third-party and
## move-only vector types (§4.2, §4.4). No dynamic ISA dispatch or CPU probing;
## not re-exported by the root `simdfony` module.
from simdfony/private/lanes import laneIndices
import simdfony/private/validation

type
  FirstMatchMask* = concept
    func firstTrue(m: Self): int

  CountMask* = concept
    func countTrue(m: Self): int

  AnyMask* = concept
    func any(m: Self): bool

  ByteReader = concept
    func lanes(t: typedesc[Self]): int
    func load(t: typedesc[Self]; xs: openArray[byte]; i: int): Self
    func splat(t: typedesc[Self]; k: byte): Self

  ByteEquality*[M] = concept of ByteReader
    func eq(a, b: Self): M

  ByteThreshold*[M] = concept of ByteReader
    func ge(a, b: Self): M

  Float32Arithmetic = concept
    func lanes(t: typedesc[Self]): int
    func load(t: typedesc[Self]; xs: openArray[float32]; i: int): Self
    func splat(t: typedesc[Self]; k: float32): Self
    func `+`(a, b: Self): Self
    func `*`(a, b: Self): Self

  DotVector* = concept of Float32Arithmetic
    func reduceAdd(x: Self): float32

  AxpyVector* = concept of Float32Arithmetic
    func store(xs: var openArray[float32]; i: int; x: Self)

func positiveWidth(width: int): int {.inline.} =
  if system.`<=`(width, 0): failInvalidRange()
  width

when defined(simdfonyCheckBackend):
  func checkedFirst(index, width: int): int {.inline.} =
    if system.`<`(index, -1) or system.`<=`(width, index): failInvalidIndex()
    index
  func checkedCount(count, width: int): int {.inline.} =
    if system.`<`(count, 0) or system.`<`(width, count): failInvalidRange()
    count

func findByte*[M: FirstMatchMask; V: ByteEquality[M]](t: typedesc[V];
    xs: openArray[byte]; key: byte): int =
  ## Return the first matching zero-based index, or -1.
  let w = positiveWidth(lanes(t))
  let needle = splat(t, key)
  var i = 0
  while system.`<=`(i, system.len(xs) - w):
    let j = firstTrue(eq(load(t, xs, i), needle))
    when defined(simdfonyCheckBackend): discard checkedFirst(j, w)
    if system.`<=`(0, j): return i + j
    i += w
  for k in laneIndices(i, system.len(xs)):
    if system.`==`(xs[k], key): return k
  -1

func countByte*[M: CountMask; V: ByteEquality[M]](t: typedesc[V];
    xs: openArray[byte]; key: byte): int =
  let w = positiveWidth(lanes(t))
  let needle = splat(t, key)
  result = 0
  var i = 0
  while system.`<=`(i, system.len(xs) - w):
    let hits = countTrue(eq(load(t, xs, i), needle))
    when defined(simdfonyCheckBackend): discard checkedCount(hits, w)
    result += hits
    i += w
  for k in laneIndices(i, system.len(xs)):
    if system.`==`(xs[k], key): inc result

func isAscii*[M: AnyMask; V: ByteThreshold[M]](t: typedesc[V];
    xs: openArray[byte]): bool =
  let w = positiveWidth(lanes(t))
  let limit = splat(t, 128'u8)
  var i = 0
  while system.`<=`(i, system.len(xs) - w):
    if any(ge(load(t, xs, i), limit)): return false
    i += w
  for k in laneIndices(i, system.len(xs)):
    if system.`<=`(128'u8, xs[k]): return false
  true

func axpy*[V: AxpyVector](t: typedesc[V]; y: var openArray[float32];
    x: openArray[float32]; a: float32) =
  requireDisjointOrIdentical(y, x)
  let w = positiveWidth(lanes(t))
  let scale = splat(t, a)
  var i = 0
  while system.`<=`(i, system.len(x) - w):
    store(y, i, load(t, y, i) + load(t, x, i) * scale)
    i += w
  for k in laneIndices(i, system.len(x)):
    y[k] = y[k] + x[k] * a

func dot*[V: DotVector](t: typedesc[V]; x, y: openArray[float32]): float32 =
  requireSameLen(system.len(x), system.len(y))
  let w = positiveWidth(lanes(t))
  var acc = splat(t, 0'f32)
  var i = 0
  while system.`<=`(i, system.len(x) - w):
    acc = acc + load(t, x, i) * load(t, y, i)
    i += w
  result = reduceAdd(acc)
  for k in laneIndices(i, system.len(x)):
    result = result + x[k] * y[k]
