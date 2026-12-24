## Each single-lane backend supplies only what its kernel uses.
import simdfony, std/[assertions, syncio]

type
  Find = distinct byte
  Count = distinct byte
  Classify = distinct byte
  Hit = distinct bool
  Frequency = distinct bool
  NonAscii = distinct bool
  ByteLane = Find | Count | Classify

func lanes[V: ByteLane](_: typedesc[V]): int = 1
func load[V: ByteLane](_: typedesc[V]; xs: openArray[byte]; i: int): V = V(xs[i])
func splat[V: ByteLane](_: typedesc[V]; k: byte): V = V(k)
func eq(a, b: Find): Hit = Hit(byte(a) == byte(b))
func eq(a, b: Count): Frequency = Frequency(byte(a) == byte(b))
func ge(a, b: Classify): NonAscii = NonAscii(byte(a) >= byte(b))
func firstTrue(m: Hit): int =
  if bool(m): 0 else: -1
func countTrue(m: Frequency): int = int(bool(m))
func any(m: NonAscii): bool = bool(m)

type
  Product = distinct float32
  Update = distinct float32
  FloatLane = Product | Update

func lanes[V: FloatLane](_: typedesc[V]): int = 1
func load[V: FloatLane](_: typedesc[V]; xs: openArray[float32]; i: int): V = V(xs[i])
func splat[V: FloatLane](_: typedesc[V]; k: float32): V = V(k)
func `+`[V: FloatLane](a, b: V): V = V(float32(a) + float32(b))
func `*`[V: FloatLane](a, b: V): V = V(float32(a) * float32(b))
func reduceAdd(v: Product): float32 = float32(v)
func store(xs: var openArray[float32]; i: int; v: Update) = xs[i] = float32(v)

# Existing clients can keep abstracting over the combined contracts.
func allBytes[M: SearchMask; V: ByteVector[M]](t: typedesc[V]; xs: openArray[byte]): bool =
  t.findByte(xs, 0'u8) == 1 and t.countByte(xs, 0'u8) == 2 and not t.isAscii(xs)

func both[V: Float32Vector](t: typedesc[V]; x: openArray[float32];
                           y: var openArray[float32]): float32 =
  t.axpy(y, x, 2'f32)
  t.dot(x, y)

let bytes = [42'u8, 0'u8, 0xff'u8, 0'u8]
assert Find.findByte(bytes, 0'u8) == 1
assert Find.findByte(bytes, 1'u8) == -1
assert Count.countByte(bytes, 0'u8) == 2
assert not Classify.isAscii(bytes)
assert Classify.isAscii(bytes.toOpenArray(0, 1))
assert allBytes(Pack[2, byte], bytes)
let x = [1'f32, 2'f32, 3'f32]
var y = [2'f32, 1'f32, 0'f32]
assert Product.dot(x, y) == 4'f32
Update.axpy(y, x, 2'f32)
assert y[0] == 4'f32 and y[1] == 5'f32 and y[2] == 6'f32
assert both(Pack[2, float32], x, y) == 60'f32
echo "minimal and combined contracts ok"
