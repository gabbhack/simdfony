## Register operations used only inside a gated, target-specific Nimony loop.
import ../filterloops, ../policy

when hasFilterTarget or defined(nimonyPlugin):
  var filterTarget* {.importc: "SF_FILTER_TARGET", header: "${path}/predicates.h".}: cstring
  type Register {.importc: "sf_byte_register", header: "${path}/predicates.h", bycopy.} = object
  func readBlock(p: ptr byte): Register {.importc: "sf_read_bytes", header: "${path}/predicates.h".}
  func compare(v: Register; k: byte; op: cint): uint64 {.importc: "sf_keep_mask", header: "${path}/predicates.h".}
  func compressBytes(v: Register; mask: uint64): Register {.importc: "sf_pack_bytes", header: "${path}/predicates.h".}
  func writeBlock(p: ptr byte; v: Register) {.importc: "sf_write_bytes", header: "${path}/predicates.h".}
  func population(mask: uint64): cint {.importc: "__builtin_popcountll", header: "${path}/predicates.h".}

# Intel unsigned compare immediates; 3 and 7 are constant predicates.
template immediate(op: untyped): untyped {.untyped.} =
  when op == testEq: 0.cint
  elif op == testLt: 1.cint
  elif op == testLe: 2.cint
  elif op == testNe: 4.cint
  elif op == testGe: 5.cint
  else: 6.cint

when hasFilterTarget or defined(nimonyPlugin):
  # Bind every address calculation here, never in the consuming module. The
  # body reports the number of set bits (0..64), so written <= i. Both
  # spans are complete and the current block is loaded before any write.
  iterator byteBlocks(xs: var openArray[byte]; i, written, kept: var int):
      tuple[src, dst: ptr byte, shifted: bool] =
    while i <= xs.len - filterBlock:
      yield (src: addr xs[i], dst: addr xs[written], shifted: written != i)
      inc written, kept
      inc i, filterBlock

# The predicate cannot observe the discarded suffix. A mixed block may
# overwrite 64 bytes; the following iteration overwrites any dead padding.
template wideFilter*(xs, key, op: untyped): untyped {.untyped.} =
  var i, written, kept = 0
  for part in byteBlocks(xs, i, written, kept):
    let v = readBlock(part.src)
    let mask = compare(v, key, immediate(op))
    case mask
    of 0'u64: discard
    of 0xffffffffffffffff'u64:
      if part.shifted: writeBlock(part.dst, v)
    else: writeBlock(part.dst, compressBytes(v, mask))
    kept = system.int(population(mask))
  return finishFilter[op](xs, key, i, written)
