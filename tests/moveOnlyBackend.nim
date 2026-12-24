## A client deliberately stricter than the real, copyable Pack.
import simdfony, std/[assertions, syncio]

type
  Bytes = object
    lane: byte
  Predicate = object
    hit: bool
  Floats = object
    lane: float32

proc `=copy`(dest: var Bytes; src: Bytes) {.error.}
proc `=copy`(dest: var Predicate; src: Predicate) {.error.}
proc `=copy`(dest: var Floats; src: Floats) {.error.}

func lanes(_: typedesc[Bytes]): int = 1
func splat(_: typedesc[Bytes]; key: byte): Bytes = Bytes(lane: key)
func load(_: typedesc[Bytes]; xs: openArray[byte]; i: int): Bytes = Bytes(lane: xs[i])
func eq(a, b: Bytes): Predicate = Predicate(hit: a.lane == b.lane)
func ge(a, b: Bytes): Predicate = Predicate(hit: a.lane >= b.lane)
func firstTrue(m: Predicate): int =
  if m.hit: 0 else: -1
func countTrue(m: Predicate): int = int(m.hit)
func any(m: Predicate): bool = m.hit

func lanes(_: typedesc[Floats]): int = 1
func splat(_: typedesc[Floats]; k: float32): Floats = Floats(lane: k)
func load(_: typedesc[Floats]; xs: openArray[float32]; i: int): Floats = Floats(lane: xs[i])
func store(xs: var openArray[float32]; i: int; v: Floats) = xs[i] = v.lane
func `+`(a, b: Floats): Floats = Floats(lane: a.lane + b.lane)
func `*`(a, b: Floats): Floats = Floats(lane: a.lane * b.lane)
func reduceAdd(a: Floats): float32 = a.lane

proc expect(condition: bool) =
  if not condition: failedAssertImpl("wrong witness result")

proc main() =
  let data = [1'u8, 0'u8, 2'u8, 255'u8, 0'u8]
  expect Bytes.findByte(data, 0'u8) == 1
  expect Bytes.countByte(data, 0'u8) == 2
  expect not Bytes.isAscii(data)
  let x = [1'f32, 2'f32, 3'f32]
  var y = [2'f32, 1'f32, 0'f32]
  expect Floats.dot(x, y) == 4'f32
  Floats.axpy(y, x, 2'f32)
  expect Floats.dot(x, y) == 32'f32
  # A last use is movable. Keeping original alive forces the forbidden copy.
  let original = Bytes.splat(1'u8)
  let other = original
  expect other.lane == 1'u8
  when defined(simdfonyTestCopy): expect original.lane == 1'u8
  echo "move-only kernels ok"

main()
