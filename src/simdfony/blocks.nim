## Read-only block iterators and in-place lane-local transforms.
import simdfony/vectors
from simdfony/private/trusted/capabilities import x86Kernels
when x86Kernels: from simdfony/private/trusted/filter import tryFilter64
from simdfony/private/lanes import laneIndices
import std/options

# Leave i at the start of the tail, without division or an extra traversal.
iterator readFull[N: static[int]; T: Lane](xs: openArray[T]; V: typedesc[Pack[N, T]];
    i: var int): Pack[N, T] =
  while i <= xs.len - N:
    yield V.load(xs, i)
    inc i, N

# Nimony can inline a variable argument by reference. Both readers snapshot
# the descriptor before yielding so rebinding the caller's view cannot redirect them.
iterator fullPacks*[N: static[int]; T: Lane](xs: openArray[T]; V: typedesc[Pack[N, T]]):
    tuple[offset: int, value: Pack[N, T]] =
  ## Consecutive complete packs. The caller handles `xs.len mod N` remaining lanes.
  let span = xs
  var i = 0
  for v in span.readFull(V, i):
    yield (i, v)

iterator packs*[N: static[int]; T: Lane](xs: openArray[T]; V: typedesc[Pack[N, T]]):
    tuple[offset: int, value: Pack[N, T], active: Mask[N]] =
  ## Full packs and at most one zero-padded tail. Offsets count elements, not
  ## bytes. Mask results with `active` if the padding might contribute.
  let span = xs
  var i = 0
  let full = V.firstN(N)
  for v in span.readFull(V, i):
    yield (i, v, full)
  if i < span.len:
    let (v, n) = V.loadPart(span, i)
    yield (i, v, V.firstN(n))

include private/activepacks

iterator mutablePacks[N: static[int]; T: Lane](xs: var openArray[T]; V: typedesc[Pack[N, T]]):
    var Pack[N, T] =
  # The checked var parameter enforces mutability even from an untyped template.
  var i = 0
  for v in xs.readFull(V, i):
    var current = v
    yield current
    xs.store(i, current)
  if i < xs.len:
    var tail = V.loadPart(xs, i)
    yield tail.value
    xs.storePart(i, tail.value, tail.count)

template simdMap*[N: static[int]; T: Lane](t: typedesc[Pack[N, T]];
    values: var openArray[T]; item, expression: untyped) {.untyped.} =
  ## The final pack is padded with zeros. Only active lanes are stored.
  for current in mutablePacks(values, t):
    let item = current
    current = expression
include private/collections
