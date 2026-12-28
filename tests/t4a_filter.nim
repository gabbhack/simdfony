## T4a tests for whole-span byte filtering (`filterloops.nim`, `trusted/filter.{h,nim}`)
## (§7.6–7.7, §9.2 T4a, §10.1, §11.5).
##
## Covers:
## - All 65,536 ordered (key, value) pairs x 6 ByteCmp ops on both full 64-byte blocks and tails
## - Mask patterns: empty (all dropped), full (all kept), single-bit, alternating, pseudo-random,
##   and transitions after prefix shifts
## - Write bounds (sentinel guard bytes before & after slice untouched) and prefix stability
## - All 5 Execution policies (reference, max128, max256, max512, autoSelect)
## - Hostile client overloads immunity
## - Optional `-d:simdfonyFilterModel` forced-include model checks verifying exact probe count
##   (0 on len<64, reference, max128, max256; 1 on autoSelect/max512 with len>=64),
##   BW-without-VBMI2 rejection (0 hardware calls), and exact `len div 64` block count when VBMI2 present.
import std/[assertions, syncio]
import simdfony/[execution, byte_types, bytes]

when defined(simdfonyFilterModel):
  {.compile: "filter_elf/model_state.c".}
  proc modelSetVbmi2(
    v: cint
  ) {.importc: "sf_model_set_vbmi2", header: "${path}/filter_elf/model.h".}

  proc modelGetVbmi2(): cint {.
    importc: "sf_model_get_vbmi2", header: "${path}/filter_elf/model.h"
  .}

  proc modelReset() {.importc: "sf_model_reset", header: "${path}/filter_elf/model.h".}
  proc modelQueries(): cint {.
    importc: "sf_model_get_queries", header: "${path}/filter_elf/model.h"
  .}

  proc modelHwCalls(): cint {.
    importc: "sf_model_get_hw_calls", header: "${path}/filter_elf/model.h"
  .}

  proc modelBlocks(): cint {.
    importc: "sf_model_get_blocks", header: "${path}/filter_elf/model.h"
  .}

  proc modelLastOp(): cint {.
    importc: "sf_model_get_last_op", header: "${path}/filter_elf/model.h"
  .}

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

func oracleKeep(op: ByteCmp, value, key: byte): bool {.noinline.} =
  case op
  of byteEq:
    value == key
  of byteNe:
    value != key
  of byteLt:
    value < key
  of byteLe:
    value <= key
  of byteGt:
    value > key
  of byteGe:
    value >= key

proc runKeep(op: ByteCmp, exec: Execution, xs: var openArray[byte], key: byte): int =
  case op
  of byteEq:
    keepBytesWith[byteEq](exec, xs, key)
  of byteNe:
    keepBytesWith[byteNe](exec, xs, key)
  of byteLt:
    keepBytesWith[byteLt](exec, xs, key)
  of byteLe:
    keepBytesWith[byteLe](exec, xs, key)
  of byteGt:
    keepBytesWith[byteGt](exec, xs, key)
  of byteGe:
    keepBytesWith[byteGe](exec, xs, key)

proc verifyCase(input: openArray[byte], offset: int, key: byte, exec: Execution) =
  var storage = default(array[642, byte])
  for op in low(ByteCmp) .. high(ByteCmp):
    storage[offset - 1] = 0xA5'u8
    storage[offset + input.len] = 0x5A'u8
    var dst = storage.toOpenArray(offset, offset + input.len - 1)
    for i in 0 ..< input.len:
      dst[i] = input[i]
    when defined(simdfonyFilterModel):
      modelReset()
    let gotLen = runKeep(op, exec, dst, key)
    when defined(simdfonyFilterModel):
      let expectProbe = (input.len >= 64) and (exec == autoSelect or exec == max512)
      let expectHw = expectProbe and (int(modelGetVbmi2()) != 0)
      must(int(modelQueries()) == int(expectProbe), "wrong filter probe count")
      must(int(modelHwCalls()) == int(expectHw), "wrong filter hw call count")
      if expectHw:
        must(int(modelBlocks()) == input.len div 64, "wrong filter block count")
        must(int(modelLastOp()) == ord(op), "wrong filter op dispatched")
    # Guard bytes outside slice MUST remain untouched
    must(storage[offset - 1] == 0xA5'u8, "left guard byte overwritten")
    must(storage[offset + input.len] == 0x5A'u8, "right guard byte overwritten")
    # Verify exact length and stable prefix against independent scalar oracle
    var expectedLen = 0
    for i in 0 ..< input.len:
      let v = input[i]
      if oracleKeep(op, v, key):
        must(expectedLen < gotLen and dst[expectedLen] == v, "stable prefix mismatch")
        inc expectedLen
    must(gotLen == expectedLen, "filtered length mismatch")

proc testAll65536Pairs() =
  # Permuted 512-byte buffer covers all 256 byte values twice (in full 64-byte blocks)
  var values = default(array[512, byte])
  for i in 0 ..< values.len:
    values[i] = byte((i * 73 + 131) mod 256)

  when defined(simdfonyFilterModel):
    # BW without VBMI2 must never enter hardware filter even on autoSelect/max512 with len=512
    modelSetVbmi2(0)
    for exec in low(Execution) .. high(Execution):
      verifyCase(values, 1, 128'u8, exec)
    # Now enable VBMI2 and verify ceilings: reference/max128/max256 still do 0 probes & 0 hw calls!
    modelSetVbmi2(1)
    for exec in low(Execution) .. high(Execution):
      verifyCase(values, 7, 128'u8, exec)
      verifyCase(values.toOpenArray(0, 62), 3, 128'u8, exec) # len=63 -> 0 probes
      verifyCase(values.toOpenArray(0, 63), 3, 128'u8, exec) # len=64 -> eligible

  # All 256 keys x all 256 values x 6 ops on full blocks AND 32-byte tails
  for k in 0 .. 255:
    verifyCase(values, (k mod 64) + 1, byte(k), autoSelect)
    for j in 0 .. 7:
      verifyCase(values.toOpenArray(j * 32, j * 32 + 31), 1, byte(k), autoSelect)

proc testMaskPatternsAndTails() =
  var buf = default(array[260, byte])
  # Block 0: all 0 (all-dropped / all-kept), Block 1: all 255, Block 2: alternating, Block 3: single-hit + shifts
  for i in 0 ..< 64:
    buf[i] = 0'u8
  for i in 64 ..< 128:
    buf[i] = 255'u8
  for i in 128 ..< 192:
    buf[i] = if (i and 1) == 0: 100'u8 else: 200'u8
  for i in 192 ..< 260:
    buf[i] = byte((i * 19 + 5) and 255)

  for n in 0 .. 257:
    for k in [0'u8, 1'u8, 100'u8, 127'u8, 128'u8, 200'u8, 254'u8, 255'u8]:
      verifyCase(buf.toOpenArray(0, n - 1), 1 + (n mod 64), k, autoSelect)

  # Single-lane hits at every position 0..63 in first and second block (transition after shift)
  var single = default(array[135, byte])
  for pos in 0 ..< 64:
    for i in 0 ..< single.len:
      single[i] = 10'u8
    single[pos] = 200'u8
    single[64 + pos] = 200'u8
    verifyCase(single, 1, 200'u8, autoSelect)
    verifyCase(single, 1, 200'u8, max512)
    verifyCase(single, 1, 200'u8, max256)
    verifyCase(single, 1, 200'u8, max128)
    verifyCase(single, 1, 200'u8, reference)

proc testHostileOverloads() =
  func len(x: openArray[byte]): int =
    9999
  func `<`(a, b: byte): bool =
    false
  func `<=`(a, b: byte): bool =
    false
  func `==`(a, b: byte): bool =
    false
  for exec in [autoSelect, reference]:
    var data = default(array[130, byte])
    for i in 0 ..< 130:
      data[i] = byte(i)
    let n = keepBytesWith[byteGe](exec, data, 100'u8)
    must(n == 30, "hostile overloads broke keepBytesWith")
    for i in 0 ..< 30:
      must(
        system.`==`(data[i], byte(100 + i)),
        "hostile overloads corrupted filtered bytes",
      )

testAll65536Pairs()
testMaskPatternsAndTails()
testHostileOverloads()
echo "t4a_filter ok (65536 pairs x 6 ops + tails/masks/sentinels + all Execution modes + hostile overloads)"
