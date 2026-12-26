## T5 tests for `simdfony/fixed`: move-only backend types (deleted `=copy`),
## all 5 fixed-width structural kernels, `Pack` compatibility, and span/length
## validation on `axpy` and `dot` even under `-d:noAssertions`.
import std/[assertions, cmdline, envvars, osproc, strutils, syncio]
import simdfony/[fixed, packs]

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

proc must(cond: bool; msg: string) =
  if not cond: failedAssertImpl(msg)

proc testMoveOnlyAndPacks() =
  let data = [1'u8, 0'u8, 2'u8, 255'u8, 0'u8]
  must(Bytes.findByte(data, 0'u8) == 1, "move-only findByte")
  must(Bytes.findByte(data, 99'u8) == -1, "move-only findByte miss")
  must(Bytes.countByte(data, 0'u8) == 2, "move-only countByte")
  must(not Bytes.isAscii(data), "move-only isAscii false")
  must(Bytes.isAscii([1'u8, 65, 127]), "move-only isAscii true")

  let x = [1'f32, 2'f32, 3'f32]
  var y = [2'f32, 1'f32, 0'f32]
  must(Floats.dot(x, y) == 4'f32, "move-only dot")
  Floats.axpy(y, x, 2'f32)
  must(Floats.dot(x, y) == 32'f32, "move-only axpy + dot")
  # Exact aliasing allowed on axpy
  Floats.axpy(y, y, 1'f32)
  must(y[0] == 8'f32 and y[1] == 10'f32 and y[2] == 12'f32, "move-only exact alias axpy")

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
  let original = Bytes.splat(1'u8)
  let other = original
  must(other.lane == 1'u8, "move succeeded")
  when defined(simdfonyTestCopy): must(original.lane == 1'u8, "copy check")

proc runChild(mode: string) =
  let dyn = if paramCount() > 99: 1 else: 0
  var a = [1'f32, 1, 1, 1, 1, 1]
  case mode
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

proc runCmd(cmd: string): (string, int) =
  try:
    result = execCmdEx(cmd)
  except:
    failedAssertImpl("execCmdEx failed: " & cmd)

proc testChildFailures() =
  let runner = getEnv("SIMDFONY_TEST_RUNNER")
  let exe = if runner.len > 0: runner & " " & quoteShell(paramStr(0)) else: quoteShell(paramStr(0))
  const cases = [
    ("axpy-len", "Simdfony: length-mismatch"),
    ("axpy-overlap", "Simdfony: span-overlap"),
    ("dot-len", "Simdfony: length-mismatch")
  ]
  for i in 0 ..< cases.len:
    let mode = cases[i][0]
    let expected = "[Assertion Failure] " & cases[i][1]
    let (outp, code) = runCmd(exe & " --child " & mode)
    must(code == 1, mode & ": expected exit 1, got " & $code & " out=" & outp)
    must(expected in outp, mode & ": expected '" & expected & "' in: " & outp)
    must("REACHED" notin outp, mode & ": reached past failure")

if paramCount() >= 2 and paramStr(1) == "--child":
  runChild(paramStr(2))
else:
  testMoveOnlyAndPacks()
  testChildFailures()
  echo "t5_fixed ok (move-only backend, 5 fixed kernels, 3 child validation tests)"
