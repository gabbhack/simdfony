## T1 tests for `src/simdfony/private/validation.nim`, `execution.nim`, and `byte_types.nim`
## (§4.3, §5.1, §5.2, §10.1, §11.5).
##
## Run without args: executes all pure `check*` / `try*` tests AND spawns itself as
## child processes to verify exit code 1 + `[Assertion Failure] Simdfony: <code>`
## before any probe or callback even when compiled with `-d:noAssertions`.
import std/[assertions, cmdline, envvars, osproc, strutils, syncio]
import simdfony/[execution, byte_types]
import simdfony/private/validation

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

proc emitMarkers() =
  echo "PROBE_REACHED"
  echo "CALLBACK_REACHED"

proc runChild(mode: string) =
  var a = default(array[10, float32])
  var b = default(array[10, float32])
  let dynLen = 10 + (if paramCount() > 99: 1 else: 0) # runtime non-constant value
  case mode
  of "ok":
    requireDisjointOrIdentical(
      a.toOpenArray(0, dynLen - 1), b.toOpenArray(0, dynLen - 1)
    )
    emitMarkers()
  of "length-mismatch":
    requireSameLen(dynLen, dynLen - 1)
    emitMarkers()
  of "invalid-range":
    requireRange(dynLen, dynLen - 2, 4)
    emitMarkers()
  of "invalid-range-first":
    requireFirst(dynLen, dynLen + 1)
    emitMarkers()
  of "invalid-range-byte":
    let lo = byte(dynLen)
    let hi = byte(dynLen - 1)
    requireByteRange(lo, hi)
    emitMarkers()
  of "invalid-range-part-count":
    requirePartStore(dynLen, 0, 17, 16)
    emitMarkers()
  of "invalid-range-part-offset":
    requirePartStore(dynLen, dynLen + 1, 0, 16)
    emitMarkers()
  of "scratch-short":
    requireScratch(a.toOpenArray(0, dynLen - 1), b.toOpenArray(0, dynLen - 2))
    emitMarkers()
  of "span-overlap-partial":
    # A2 reproducer: len 5 starting at 1 vs len 5 starting at 0
    requireDisjointOrIdentical(a.toOpenArray(1, 5), a.toOpenArray(0, 4))
    emitMarkers()
  of "span-overlap-identical-disjoint":
    # mapBlocksInto forbids identical
    requireDisjoint(a.toOpenArray(0, 4), a.toOpenArray(0, 4))
    emitMarkers()
  of "span-overlap-scratch-suffix":
    # data = a[4..7] (len 4), scratch = a[0..5] (len 6 >= 4, overlaps in indices 4..5!)
    requireScratch(a.toOpenArray(4, 7), a.toOpenArray(0, 5))
    emitMarkers()
  of "span-overlap-within":
    requireWithinRanges(6, 1, 0, 5)
    emitMarkers()
  of "invalid-index":
    requireIndex(dynLen, dynLen)
    emitMarkers()
  of "order-length-before-overlap":
    # Overlapping AND unequal lengths -> MUST report length-mismatch, NOT span-overlap
    requireDisjointOrIdentical(a.toOpenArray(0, 5), a.toOpenArray(1, 4))
    emitMarkers()
  of "order-scratch-before-overlap":
    # Overlapping AND short scratch -> MUST report scratch-short, NOT span-overlap
    requireScratch(a.toOpenArray(0, 5), a.toOpenArray(1, 4))
    emitMarkers()
  of "order-range-before-overlap":
    # Overlapping AND out-of-range dst -> MUST report invalid-range, NOT span-overlap
    requireWithinRanges(6, 3, 2, 5)
    emitMarkers()
  of "span-overlap-typed-same-start":
    # Cross-type uint16 / float32 views at same buffer start -> MUST report span-overlap
    let u16p = cast[ptr UncheckedArray[uint16]](addr a[0])
    requireDisjointTyped(a.toOpenArray(0, 2), u16p.toOpenArray(0, 2))
    emitMarkers()
  of "span-overlap-typed-partial":
    # float32[0..2] (bytes 0..12) vs uint16[5..7] (bytes 10..16) -> overlap
    let u16p = cast[ptr UncheckedArray[uint16]](addr a[0])
    requireDisjointTyped(a.toOpenArray(0, 2), u16p.toOpenArray(5, 7))
    emitMarkers()
  of "order-typed-length-before-overlap":
    # Cross-type overlapping AND unequal lengths -> MUST report length-mismatch first
    let u16p = cast[ptr UncheckedArray[uint16]](addr a[0])
    requireDisjointTyped(a.toOpenArray(0, 3), u16p.toOpenArray(0, 2))
    emitMarkers()
  else:
    failedAssertImpl("unknown child mode: " & mode)

proc testTypes() =
  # Zero value of Execution must be autoSelect (§4.3)
  must(default(Execution) == autoSelect, "default(Execution) must be autoSelect")
  must(ord(autoSelect) == 0, "ord(autoSelect) must be 0")
  let r: ByteRun = (stop: 3, nonAscii: true)
  must(r.stop == 3 and r.nonAscii, "ByteRun fields")
  must(ord(byteEq) == 0 and ord(byteGe) == 5, "ByteCmp enum order")

proc testPureValidators() =
  # checkRange: overflow safety, boundary n=0 at start=len, low/high(int)
  must(checkRange(10, 0, 10) == checkOk, "full range ok")
  must(checkRange(10, 10, 0) == checkOk, "start==len with count==0 ok")
  must(checkRange(0, 0, 0) == checkOk, "empty buffer start=0 count=0 ok")
  must(
    checkRange(10, 11, 0) == checkInvalidRange, "start>len even with count==0 invalid"
  )
  must(checkRange(10, -1, 0) == checkInvalidRange, "start<0 invalid")
  must(checkRange(10, 0, -1) == checkInvalidRange, "count<0 invalid")
  must(checkRange(10, 0, 11) == checkInvalidRange, "count>len invalid")
  must(checkRange(-1, 0, 0) == checkInvalidRange, "negative len invalid")
  must(checkRange(10, high(int), 1) == checkInvalidRange, "start=high(int) invalid")
  must(
    checkRange(10, high(int) - 1, 4) == checkInvalidRange,
    "start+count overflow invalid",
  )
  must(checkRange(10, low(int), 1) == checkInvalidRange, "start=low(int) invalid")
  must(checkRange(10, 0, high(int)) == checkInvalidRange, "count=high(int) invalid")
  must(checkRange(10, 0, low(int)) == checkInvalidRange, "count=low(int) invalid")

  # checkPartStore (§5.2 storePart row)
  must(checkPartStore(10, 10, 0, 16) == checkOk, "storePart i=L, n=0 ok")
  must(checkPartStore(10, 11, 0, 16) == checkInvalidRange, "storePart i>L, n=0 invalid")
  must(checkPartStore(10, 0, 11, 16) == checkInvalidRange, "storePart n>L invalid")
  must(checkPartStore(20, 0, 17, 16) == checkInvalidRange, "storePart n>N invalid")
  must(checkPartStore(20, 0, -1, 16) == checkInvalidRange, "storePart n<0 invalid")
  must(checkPartStore(20, 4, 16, 16) == checkOk, "storePart exact fit ok")
  must(checkPartStore(20, 5, 16, 16) == checkInvalidRange, "storePart past end invalid")

  # checkFirst (§7.2, §5.2 loadPart)
  for first in 0 .. 10:
    must(checkFirst(10, first) == checkOk, "valid first")
  must(checkFirst(10, -1) == checkInvalidRange, "first=-1")
  must(checkFirst(10, 11) == checkInvalidRange, "first=len+1")
  must(checkFirst(10, low(int)) == checkInvalidRange, "first=low(int)")
  must(checkFirst(10, high(int)) == checkInvalidRange, "first=high(int)")

  # checkByteRange (§5.1, §7.2, §7.4)
  must(checkByteRange(0'u8, 0'u8) == checkOk, "0..0 ok")
  must(checkByteRange(255'u8, 255'u8) == checkOk, "255..255 ok")
  must(checkByteRange(0'u8, 255'u8) == checkOk, "0..255 ok")
  must(checkByteRange(0x30'u8, 0x39'u8) == checkOk, "digits ok")
  must(checkByteRange(1'u8, 0'u8) == checkInvalidRange, "1..0 invalid")
  must(checkByteRange(255'u8, 0'u8) == checkInvalidRange, "255..0 invalid")
  must(checkByteRange(128'u8, 127'u8) == checkInvalidRange, "128..127 invalid")

  # checkIndex (§5.2)
  must(checkIndex(0, 0) == checkInvalidIndex, "empty length index 0 invalid")
  must(checkIndex(4, -1) == checkInvalidIndex, "index -1 invalid")
  must(checkIndex(4, low(int)) == checkInvalidIndex, "index low(int) invalid")
  for i in 0 ..< 4:
    must(checkIndex(4, i) == checkOk, "valid index")
  must(checkIndex(4, 4) == checkInvalidIndex, "index == len invalid")
  must(checkIndex(4, high(int)) == checkInvalidIndex, "index high(int) invalid")

  # checkSameLen & checkScratchLen
  must(checkSameLen(5, 5) == checkOk, "same len ok")
  must(checkSameLen(5, 4) == checkLengthMismatch, "len mismatch")
  must(checkScratchLen(5, 5) == checkOk, "scratch exact ok")
  must(checkScratchLen(5, 8) == checkOk, "scratch larger ok")
  must(checkScratchLen(5, 4) == checkScratchShort, "scratch short")

  # Span checks & priority order (shape/range BEFORE overlap)
  var buf = [1'f32, 2, 3, 4, 5, 6, 7, 8]
  must(
    checkDisjointOrIdentical(buf.toOpenArray(0, 3), buf.toOpenArray(0, 3)) == checkOk,
    "identical allowed for axpy/simdLoop",
  )
  must(
    checkDisjointOrIdentical(buf.toOpenArray(0, 3), buf.toOpenArray(4, 7)) == checkOk,
    "adjacent disjoint allowed",
  )
  must(
    checkDisjointOrIdentical(buf.toOpenArray(1, 5), buf.toOpenArray(0, 4)) ==
      checkSpanOverlap,
    "partial overlap rejected",
  )
  must(
    checkDisjointOrIdentical(buf.toOpenArray(0, 5), buf.toOpenArray(1, 4)) ==
      checkLengthMismatch,
    "length-mismatch must precede span-overlap",
  )

  must(
    checkDisjoint(buf.toOpenArray(0, 3), buf.toOpenArray(4, 7)) == checkOk,
    "mapBlocksInto disjoint ok",
  )
  must(
    checkDisjoint(buf.toOpenArray(0, 3), buf.toOpenArray(0, 3)) == checkSpanOverlap,
    "mapBlocksInto identical rejected",
  )
  must(
    checkDisjoint(buf.toOpenArray(0, -1), buf.toOpenArray(0, -1)) == checkOk,
    "empty spans disjoint ok",
  )
  must(
    checkDisjoint(buf.toOpenArray(0, 4), buf.toOpenArray(0, 3)) == checkLengthMismatch,
    "mapBlocksInto length-mismatch precedes span-overlap",
  )

  # Cross-type checkDisjointTyped (float32 vs uint16 views)
  let u16p = cast[ptr UncheckedArray[uint16]](addr buf[0])
  must(
    checkDisjointTyped(buf.toOpenArray(0, 2), u16p.toOpenArray(0, 2)) == checkSpanOverlap,
    "typed same-start f32/u16 rejected",
  )
  must(
    checkDisjointTyped(u16p.toOpenArray(0, 2), buf.toOpenArray(0, 2)) == checkSpanOverlap,
    "typed same-start u16/f32 rejected",
  )
  must(
    checkDisjointTyped(buf.toOpenArray(0, 2), u16p.toOpenArray(5, 7)) == checkSpanOverlap,
    "typed partial overlap f32/u16 rejected",
  )
  must(
    checkDisjointTyped(buf.toOpenArray(0, 2), u16p.toOpenArray(6, 8)) == checkOk,
    "typed adjacent disjoint f32/u16 ok",
  )
  must(
    checkDisjointTyped(u16p.toOpenArray(0, 2), buf.toOpenArray(2, 4)) == checkOk,
    "typed disjoint u16/f32 ok",
  )
  must(
    checkDisjointTyped(buf.toOpenArray(0, -1), u16p.toOpenArray(0, -1)) == checkOk,
    "typed empty same-start ok",
  )
  must(
    checkDisjointTyped(buf.toOpenArray(0, 3), u16p.toOpenArray(0, 2)) ==
      checkLengthMismatch,
    "typed length-mismatch precedes span-overlap",
  )

  must(
    checkScratch(buf.toOpenArray(0, 2), buf.toOpenArray(3, 7)) == checkOk,
    "partitionBlocks disjoint scratch ok",
  )
  must(
    checkScratch(buf.toOpenArray(4, 7), buf.toOpenArray(0, 5)) == checkSpanOverlap,
    "partitionBlocks overlap in scratch suffix rejected",
  )
  must(
    checkScratch(buf.toOpenArray(0, 5), buf.toOpenArray(1, 4)) == checkScratchShort,
    "partitionBlocks scratch-short precedes span-overlap",
  )

  # checkWithinRanges
  must(checkWithinRanges(6, 1, 0, 5) == checkSpanOverlap, "A2 within overlap")
  must(checkWithinRanges(6, 0, 1, 5) == checkSpanOverlap, "A2 within overlap reversed")
  must(checkWithinRanges(6, 1, 1, 5) == checkOk, "within identical ok")
  must(checkWithinRanges(6, 0, 3, 3) == checkOk, "within adjacent ok")
  must(checkWithinRanges(6, 3, 0, 3) == checkOk, "within adjacent reversed ok")
  must(checkWithinRanges(6, 6, 6, 0) == checkOk, "within n=0 at end ok")
  must(
    checkWithinRanges(6, 7, 0, 0) == checkInvalidRange,
    "within dst>len with n=0 invalid",
  )
  must(
    checkWithinRanges(6, 0, 7, 0) == checkInvalidRange,
    "within src>len with n=0 invalid",
  )
  must(
    checkWithinRanges(6, 3, 2, 5) == checkInvalidRange, "within range precedes overlap"
  )

  # Simulated `try*` non-mutating pattern: verify buffer untouched on failure
  var dst = [10'f32, 20, 30, 40, 50, 60]
  let saved = dst
  proc fakeTryAxpyWithin(b: var openArray[float32], d, s, n: int): bool =
    if not isOk(checkWithinRanges(b.len, d, s, n)):
      return false
    for i in 0 ..< n:
      b[d + i] = b[d + i] + b[s + i]
    true

  must(
    not fakeTryAxpyWithin(dst, 1, 0, 5), "tryAxpyWithin must return false on overlap"
  )
  must(dst == saved, "try* must not modify buffer on error")

proc runCmd(cmd: string): (string, int) =
  try:
    result = execCmdEx(cmd)
  except:
    failedAssertImpl("execCmdEx raised unexpectedly for: " & cmd)

proc testChildFailures() =
  let runner = getEnv("SIMDFONY_TEST_RUNNER")
  let exe =
    if runner.len > 0:
      runner & " " & quoteShell(paramStr(0))
    else:
      quoteShell(paramStr(0))

  # Positive control: markers MUST appear and exit code == 0
  let (okOut, okCode) = runCmd(exe & " --child ok")
  must(okCode == 0, "positive control failed with exit " & $okCode & ": " & okOut)
  must(
    "PROBE_REACHED" in okOut and "CALLBACK_REACHED" in okOut,
    "positive control missing markers: " & okOut,
  )

  # Negative cases: exit == 1, exact error text, ZERO markers reached
  const cases = [
    ("length-mismatch", "Simdfony: length-mismatch"),
    ("invalid-range", "Simdfony: invalid-range"),
    ("invalid-range-first", "Simdfony: invalid-range"),
    ("invalid-range-byte", "Simdfony: invalid-range"),
    ("invalid-range-part-count", "Simdfony: invalid-range"),
    ("invalid-range-part-offset", "Simdfony: invalid-range"),
    ("scratch-short", "Simdfony: scratch-short"),
    ("span-overlap-partial", "Simdfony: span-overlap"),
    ("span-overlap-identical-disjoint", "Simdfony: span-overlap"),
    ("span-overlap-scratch-suffix", "Simdfony: span-overlap"),
    ("span-overlap-within", "Simdfony: span-overlap"),
    ("invalid-index", "Simdfony: invalid-index"),
    ("order-length-before-overlap", "Simdfony: length-mismatch"),
    ("order-scratch-before-overlap", "Simdfony: scratch-short"),
    ("order-range-before-overlap", "Simdfony: invalid-range"),
    ("span-overlap-typed-same-start", "Simdfony: span-overlap"),
    ("span-overlap-typed-partial", "Simdfony: span-overlap"),
    ("order-typed-length-before-overlap", "Simdfony: length-mismatch"),
  ]
  for i in 0 ..< cases.len:
    let mode = cases[i][0]
    let expected = "[Assertion Failure] " & cases[i][1]
    let (outp, code) = runCmd(exe & " --child " & mode)
    must(
      code == 1, "mode " & mode & ": expected exit 1, got " & $code & " output=" & outp
    )
    must(expected in outp, "mode " & mode & ": expected '" & expected & "' in: " & outp)
    must("PROBE_REACHED" notin outp, "mode " & mode & ": probe reached despite failure")
    must(
      "CALLBACK_REACHED" notin outp,
      "mode " & mode & ": callback reached despite failure",
    )

if paramCount() >= 2 and paramStr(1) == "--child":
  runChild(paramStr(2))
else:
  testTypes()
  testPureValidators()
  testChildFailures()
  echo "t1_checks ok (types + pure validators + 18 child-process failure checks)"
