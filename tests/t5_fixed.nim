## T5 tests for `simdfony/fixed`: move-only backend types (deleted `=copy`),
## all 5 fixed-width structural kernels, `Pack` compatibility, and span/length
## validation on `axpy` and `dot` even under `-d:noAssertions`.
import std/[assertions, syncio]
when not defined(riscv64):
  import support/child_checks
import simdfony/[fixed, packs]

type
  Bytes[N: static[int]] = object
    v: Pack[N, byte]

  Predicate[N: static[int]] = object
    v: Mask[N]

  Floats[N: static[int]] = object
    v: Pack[N, float32]

proc `=copy`[N: static[int]](dest: var Bytes[N], src: Bytes[N]) {.error.}
proc `=copy`[N: static[int]](dest: var Predicate[N], src: Predicate[N]) {.error.}
proc `=copy`[N: static[int]](dest: var Floats[N], src: Floats[N]) {.error.}

func lanes[N: static[int]](_: typedesc[Bytes[N]]): int =
  N
func splat[N: static[int]](_: typedesc[Bytes[N]], key: byte): Bytes[N] =
  Bytes[N](v: Pack[N, byte].splat(key))
func load[N: static[int]](
    _: typedesc[Bytes[N]], xs: openArray[byte], i: int
): Bytes[N] =
  Bytes[N](v: Pack[N, byte].load(xs, i))
func eq[N: static[int]](a, b: Bytes[N]): Predicate[N] =
  Predicate[N](v: a.v.eq(b.v))
func ge[N: static[int]](a, b: Bytes[N]): Predicate[N] =
  Predicate[N](v: a.v.ge(b.v))
func firstTrue[N: static[int]](m: Predicate[N]): int =
  m.v.firstTrue
func countTrue[N: static[int]](m: Predicate[N]): int =
  m.v.countTrue
func any[N: static[int]](m: Predicate[N]): bool =
  m.v.any

func lanes[N: static[int]](_: typedesc[Floats[N]]): int =
  N
func splat[N: static[int]](_: typedesc[Floats[N]], k: float32): Floats[N] =
  Floats[N](v: Pack[N, float32].splat(k))
func load[N: static[int]](
    _: typedesc[Floats[N]], xs: openArray[float32], i: int
): Floats[N] =
  Floats[N](v: Pack[N, float32].load(xs, i))
func store[N: static[int]](xs: var openArray[float32], i: int, v: Floats[N]) =
  xs.store(i, v.v)
func `+`[N: static[int]](a, b: Floats[N]): Floats[N] =
  Floats[N](v: a.v + b.v)
func `*`[N: static[int]](a, b: Floats[N]): Floats[N] =
  Floats[N](v: a.v * b.v)
func reduceAdd[N: static[int]](a: Floats[N]): float32 =
  a.v.reduceAdd

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

proc testMoveOnly[N: static[int]]() =
  # Two full vectors plus every possible tail, with a match outside lane zero.
  let data = [1'u8, 0, 2, 255, 0, 3, 4, 5, 6, 0, 7]
  var x = default(array[11, float32])
  var y = default(array[11, float32])
  for n in 0 .. data.len:
    let bytes = data.toOpenArray(0, n - 1)
    must(Bytes[N].findByte(bytes, 0'u8) == (if n < 2: -1 else: 1), "move-only findByte")
    must(Bytes[N].findByte(bytes, 99'u8) == -1, "move-only findByte miss")
    must(
      Bytes[N].countByte(bytes, 0'u8) == int(n >= 2) + int(n >= 5) + int(n >= 10),
      "move-only countByte",
    )
    must(Bytes[N].isAscii(bytes) == (n < 4), "move-only isAscii")

    var expected = 0'f32
    for i in 0 ..< n:
      x[i] = float32(i + 1)
      y[i] = 3'f32
      expected += x[i] * (3'f32 + 2'f32 * x[i])
    let xs = x.toOpenArray(0, n - 1)
    var ys = y.toOpenArray(0, n - 1)
    Floats[N].axpy(ys, xs, 2'f32)
    must(Floats[N].dot(xs, ys) == expected, "move-only axpy + dot")
    Floats[N].axpy(ys, ys, 1'f32)
    for i in 0 ..< n:
      must(y[i] == 6'f32 + 4'f32 * x[i], "move-only exact alias axpy")

proc testMoveOnlyAndPacks() =
  testMoveOnly[1]()
  testMoveOnly[4]()

  # Standard Packs also satisfy the narrow structural concepts
  let big = [0'u8, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 42, 42]
  must(U8x16.findByte(big, 42'u8) == 17, "U8x16 fixed findByte")
  must(U8x16.countByte(big, 42'u8) == 2, "U8x16 fixed countByte")
  must(U8x16.isAscii(big), "U8x16 fixed isAscii")
  var fy = [1'f32, 2, 3, 4, 5]
  let fx = [2'f32, 3, 4, 5, 6]
  F32x4.axpy(fy, fx, 2'f32)
  must(fy[0] == 5'f32 and fy[4] == 17'f32, "F32x4 fixed axpy")
  must(F32x4.dot(fx, fy) == 250'f32, "F32x4 fixed dot")

  # Verify move-only enforcement (keeping original alive forces forbidden copy when flag set)
  let original = Bytes[4].splat(1'u8)
  let other = original
  must(other.v[0] == 1'u8, "move succeeded")
  when defined(simdfonyTestCopy):
    must(original.v[0] == 1'u8, "copy check")

proc runChild(mode: string, dyn: int) =
  var a = [1'f32, 1, 1, 1, 1, 1]
  case mode
  of "ok":
    F32x4.axpy(a, a, 1'f32)
    must(F32x4.dot(a, a) == 24'f32, "fixed child axpy + dot")
    echo "OK:24"
  of "axpy-len":
    F32x4.axpy(a.toOpenArray(0, 3 + dyn), a.toOpenArray(0, 4 + dyn), 1'f32)
    echo "REACHED"
  of "axpy-overlap":
    F32x4.axpy(a.toOpenArray(1, 5 + dyn), a.toOpenArray(0, 4 + dyn), 1'f32)
    echo "REACHED"
  of "dot-len":
    discard F32x4.dot(a.toOpenArray(0, 3 + dyn), a.toOpenArray(0, 4 + dyn))
    echo "REACHED"
  else:
    failedAssertImpl("unknown mode: " & mode)

proc main() =
  when not defined(riscv64):
    if runChildIfRequested(runChild):
      return
  testMoveOnlyAndPacks()
  when not defined(riscv64):
    checkChildFailures(
      [
        ("axpy-len", "Simdfony: length-mismatch"),
        ("axpy-overlap", "Simdfony: span-overlap"),
        ("dot-len", "Simdfony: length-mismatch"),
      ],
      "OK:24",
    )
  echo "t5_fixed ok (move-only backend, 5 fixed kernels)"

main()
