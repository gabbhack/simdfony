## Shared runtime checks for lengths, ranges and overlap.
##
## Rules enforced here:
## - Pure `check*` functions return `CheckError` without side effects (for `try*` forms).
## - Panicking `require*` functions call `failedAssertImpl("Simdfony: <code>")` directly
##   (non-catchable exit code 1, active even under `-d:noAssertions`).
## - Shape/length/range violations are reported BEFORE span-overlap violations,
##   and multiple arguments of the same priority are checked in parameter order.
import std/assertions
import simdfony/private/trusted/spans

type CheckError* = enum
  checkOk
  checkLengthMismatch
  checkInvalidRange
  checkScratchShort
  checkSpanOverlap
  checkInvalidIndex

func isOk*(err: CheckError): bool {.inline.} =
  system.`==`(err, checkOk)

func failLengthMismatch*() {.noinline, noreturn.} =
  failedAssertImpl("Simdfony: length-mismatch")

func failInvalidRange*() {.noinline, noreturn.} =
  failedAssertImpl("Simdfony: invalid-range")

func failScratchShort*() {.noinline, noreturn.} =
  failedAssertImpl("Simdfony: scratch-short")

func failSpanOverlap*() {.noinline, noreturn.} =
  failedAssertImpl("Simdfony: span-overlap")

func failInvalidIndex*() {.noinline, noreturn.} =
  failedAssertImpl("Simdfony: invalid-index")

func failCheck*(err: CheckError) {.inline.} =
  case err
  of checkOk:
    discard
  of checkLengthMismatch:
    failLengthMismatch()
  of checkInvalidRange:
    failInvalidRange()
  of checkScratchShort:
    failScratchShort()
  of checkSpanOverlap:
    failSpanOverlap()
  of checkInvalidIndex:
    failInvalidIndex()

# Keep the index check next to the read for staticContracts in generic pack loads.
func checkedLane*[T](xs: openArray[T], i: int): T {.inline.} =
  if system.`<`(i, 0) or system.`<=`(system.len(xs), i):
    failInvalidRange()
  xs[i]

# --- Pure non-panicking validators ---

func checkRange*(length, start, count: int): CheckError {.inline.} =
  ## Validates `0 <= count <= length` and `0 <= start <= length - count`
  ## without computing unchecked `start + count`. Allows `start == length` when `count == 0`.
  if system.`<`(length, 0) or system.`<`(count, 0) or system.`<`(length, count):
    return checkInvalidRange
  if system.`<`(start, 0) or system.`<`(uint(length) - uint(count), uint(start)):
    return checkInvalidRange
  checkOk

func checkPartStore*(length, start, count, maxCount: int): CheckError {.inline.} =
  ## Validates `storePart`: first `0 <= count <= maxCount`, then `0 <= start <= length - count`.
  if system.`<`(maxCount, 0) or system.`<`(count, 0) or system.`<`(maxCount, count):
    return checkInvalidRange
  checkRange(length, start, count)

func checkFirst*(length, first: int): CheckError {.inline.} =
  ## Validates a starting offset `0 <= first <= length` (scan operations and `loadPart`).
  if system.`<`(length, 0) or system.`<`(first, 0) or system.`<`(length, first):
    return checkInvalidRange
  checkOk

func checkByteRange*(lo, hi: byte): CheckError {.inline.} =
  ## Validates an inclusive unsigned byte range `lo <= hi`.
  if system.`<`(hi, lo):
    return checkInvalidRange
  checkOk

func checkIndex*(length, index: int): CheckError {.inline.} =
  ## Validates a single element/lane index `0 <= index < length`.
  if system.`<=`(length, 0) or system.`<`(index, 0) or system.`<=`(length, index):
    return checkInvalidIndex
  checkOk

func checkSameLen*(aLen, bLen: int): CheckError {.inline.} =
  if not system.`==`(aLen, bLen):
    return checkLengthMismatch
  checkOk

func checkScratchLen*(dataLen, scratchLen: int): CheckError {.inline.} =
  if system.`<`(scratchLen, dataLen):
    return checkScratchShort
  checkOk

func checkNoPartialOverlap*[T](dst, src: openArray[T]): CheckError {.inline.} =
  ## Checks only the spatial relation: allows `spanDisjoint` or `spanIdentical`, rejects `spanOverlap`.
  ## Use after checking all input lengths when validating multi-input operations.
  if system.`==`(relate(dst, src), spanOverlap):
    return checkSpanOverlap
  checkOk

func checkStrictlyDisjoint*[T](a, b: openArray[T]): CheckError {.inline.} =
  ## Checks only the spatial relation: allows `spanDisjoint`, rejects `spanIdentical` and `spanOverlap`.
  if not system.`==`(relate(a, b), spanDisjoint):
    return checkSpanOverlap
  checkOk

func checkDisjointOrIdentical*[T](dst, src: openArray[T]): CheckError {.inline.} =
  ## Validates equal length first (`length-mismatch`), then rejects partial overlap (`span-overlap`).
  ## Exact aliasing (`spanIdentical`) and non-overlapping spans (`spanDisjoint`) are permitted.
  if not system.`==`(system.len(dst), system.len(src)):
    return checkLengthMismatch
  if system.`==`(relate(dst, src), spanOverlap):
    return checkSpanOverlap
  checkOk

func checkDisjoint*[T](dst, src: openArray[T]): CheckError {.inline.} =
  ## Validates equal length first (`length-mismatch`), then requires strict `spanDisjoint` (`span-overlap`).
  ## Used by `mapBlocksInto`.
  if not system.`==`(system.len(dst), system.len(src)):
    return checkLengthMismatch
  if not system.`==`(relate(dst, src), spanDisjoint):
    return checkSpanOverlap
  checkOk

func checkDisjointTyped*[A, B](
    dst: openArray[A], src: openArray[B]
): CheckError {.inline.} =
  ## Validates equal length first (`length-mismatch`), then requires strict byte-range
  ## disjointness across possibly different element types (`span-overlap`).
  ## Same start address with different element sizes (e.g. `float32` vs `uint16`) is `spanOverlap`.
  if not system.`==`(system.len(dst), system.len(src)):
    return checkLengthMismatch
  if not system.`==`(relateRaw(dst, src), spanDisjoint):
    return checkSpanOverlap
  checkOk

func checkScratch*[T](data, scratch: openArray[T]): CheckError {.inline.} =
  ## Validates `scratch.len >= data.len` first (`scratch-short`), then requires strict `spanDisjoint`
  ## for the entire `scratch` span (`span-overlap`). Used by `partitionBlocks`.
  if system.`<`(system.len(scratch), system.len(data)):
    return checkScratchShort
  if not system.`==`(relate(data, scratch), spanDisjoint):
    return checkSpanOverlap
  checkOk

func checkWithinRanges*(length, dst, src, count: int): CheckError {.inline.} =
  ## Validates two subranges `[dst, dst+count)` and `[src, src+count)` inside a buffer of `length`.
  ## Checks both ranges first (`invalid-range`), then rejects partial overlap (`span-overlap`).
  ## Exact aliasing (`dst == src`) and `count == 0` (with valid offsets `<= length`) are permitted.
  let eDst = checkRange(length, dst, count)
  if not isOk(eDst):
    return eDst
  let eSrc = checkRange(length, src, count)
  if not isOk(eSrc):
    return eSrc
  if system.`==`(count, 0) or system.`==`(dst, src):
    return checkOk
  let dist =
    if system.`<`(dst, src):
      src - dst
    else:
      dst - src
  if system.`<`(dist, count):
    return checkSpanOverlap
  checkOk

# --- Panicking validators (active even under -d:noAssertions) ---

func requireOk*(err: CheckError) {.inline.} =
  if not isOk(err):
    failCheck(err)

func requireRange*(length, start, count: int) {.inline.} =
  requireOk(checkRange(length, start, count))

func requirePartStore*(length, start, count, maxCount: int) {.inline.} =
  requireOk(checkPartStore(length, start, count, maxCount))

func requireFirst*(length, first: int) {.inline.} =
  requireOk(checkFirst(length, first))

func requireByteRange*(lo, hi: byte) {.inline.} =
  requireOk(checkByteRange(lo, hi))

func requireIndex*(length, index: int) {.inline.} =
  requireOk(checkIndex(length, index))

func requireSameLen*(aLen, bLen: int) {.inline.} =
  requireOk(checkSameLen(aLen, bLen))

func requireScratchLen*(dataLen, scratchLen: int) {.inline.} =
  requireOk(checkScratchLen(dataLen, scratchLen))

func requireNoPartialOverlap*[T](dst, src: openArray[T]) {.inline.} =
  requireOk(checkNoPartialOverlap(dst, src))

func requireStrictlyDisjoint*[T](a, b: openArray[T]) {.inline.} =
  requireOk(checkStrictlyDisjoint(a, b))

func requireDisjointOrIdentical*[T](dst, src: openArray[T]) {.inline.} =
  requireOk(checkDisjointOrIdentical(dst, src))

func requireDisjoint*[T](dst, src: openArray[T]) {.inline.} =
  requireOk(checkDisjoint(dst, src))

func requireDisjointTyped*[A, B](dst: openArray[A], src: openArray[B]) {.inline.} =
  requireOk(checkDisjointTyped(dst, src))

func requireScratch*[T](data, scratch: openArray[T]) {.inline.} =
  requireOk(checkScratch(data, scratch))

func requireWithinRanges*(length, dst, src, count: int) {.inline.} =
  requireOk(checkWithinRanges(length, dst, src, count))
