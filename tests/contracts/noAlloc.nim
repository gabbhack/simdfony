## T7 zero-allocation verification across all public V2 APIs (§10.1, §10.4).
## On C builds: interposes malloc/calloc/realloc and mi_malloc/mi_calloc/mi_realloc
## with a mandatory `newSeq` positive control proving the hook observes Nimony heap allocs.
## On native builds: executes the identical `{.noinline.}` region so `tools/allocations.sh`
## can additionally verify zero allocator call instructions in disassembled native code.
import std/[assertions, options, syncio]
import simdfony
import simdfony/[packs, blocks, loops]

when not defined(nimNativeBackend):
  {.compile: "allocations.c".}
  {.passL: "-Wl,--wrap=mi_malloc,--wrap=mi_calloc,--wrap=mi_realloc,--wrap=malloc,--wrap=calloc,--wrap=realloc".}
  proc allocations(): csize_t {.importc: "sf_allocations".}

  template assertNoAlloc(body: untyped) {.untyped.} =
    block:
      let before = allocations()
      body
      if allocations() != before:
        failedAssertImpl("Simdfony V2: unexpected heap allocation in kernel region")
else:
  template assertNoAlloc(body: untyped) {.untyped.} =
    block:
      body

func blendV2(dst: var openArray[float32]; a, b: openArray[float32]; gain: float32) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * gain + b[i]

proc checkNoAllocRegion*(data, scratch: var openArray[byte]; text: openArray[char];
                         x, y, z: var openArray[float32]) {.noinline.} =
  let plan = prepareGather([3, 0, 0, 2]).get

  # 1. Byte scans (byte + char/string, normal + With across all Execution policies)
  assertNoAlloc:
    for exec in [autoSelect, reference, max128, max256, max512]:
      let r1 = scanUntil2OrBelowWith(exec, data, 0, 0x22'u8, 0x5C'u8, 0x20'u8)
      let r2 = scanUntil2OrBelowWith(exec, text, 0, 0x22'u8, 0x5C'u8, 0x20'u8)
      if r1.stop != 0 or r2.stop != 11 or r2.nonAscii: failedAssertImpl("scanUntil2OrBelow mismatch")
      if findAnyByteWith(exec, data, 0, [0x2C'u8, 0x5D'u8]) != -1: failedAssertImpl("findAnyByte byte")
      if findAnyByteWith(exec, text, 0, [0x2C'u8, 0x5D'u8]) != 5: failedAssertImpl("findAnyByte char")
      if skipWhileInWith(exec, text, 0, [0x20'u8, 0x09'u8, 0x0A'u8, 0x0D'u8]) != 2:
        failedAssertImpl("skipWhileIn char")
      if skipWhileInRangeWith(exec, text, 2, 0x30'u8, 0x39'u8) != 5:
        failedAssertImpl("skipWhileInRange char")
      if findByteWith(exec, data, 0, 2'u8) != -1: failedAssertImpl("findByte byte")
      if findByteWith(exec, text, 0, 0x22'u8) != 11: failedAssertImpl("findByte char")
      if countByteWith(exec, data, 0, 0'u8) != data.len: failedAssertImpl("countByte byte")
      if countByteWith(exec, text, 0, 0x20'u8) != 2: failedAssertImpl("countByte char")
      if not isAsciiWith(exec, data, 0): failedAssertImpl("isAscii byte")
      if not isAsciiWith(exec, text, 0): failedAssertImpl("isAscii char")
    # Default autoSelect forms
    discard scanUntil2OrBelow(text, 6, 0x22'u8, 0x5C'u8, 0x20'u8)
    discard findAnyByte(text, 5, [0x2C'u8, 0x5D'u8])
    discard skipWhileIn(data, 0, [0'u8])
    discard skipWhileInRange(data, 0, 0'u8, 1'u8)
    discard findByte(data, 0, 1'u8)
    discard countByte(data, 0, 0'u8)
    discard isAscii(data, 0)

  # 2. Byte filters (keepBytes / removeByte across Execution policies)
  assertNoAlloc:
    for exec in [autoSelect, reference, max128, max256, max512]:
      if removeByteWith(exec, data, 1'u8) != data.len: failedAssertImpl("removeByteWith")
      if keepBytesWith[byteGe](exec, data, 0'u8) != data.len: failedAssertImpl("keepBytesWith")
    if removeByte(data, 1'u8) != data.len: failedAssertImpl("removeByte")
    if keepBytes[byteEq](data, 0'u8) != data.len: failedAssertImpl("keepBytes")

  # 3. Float32 slice kernels + try* (valid and error paths) + simdLoop
  assertNoAlloc:
    for exec in [autoSelect, reference, max128, max256, max512]:
      axpyWith(exec, y, x, 1'f32)
      discard dotFastWith(exec, x, y)
    axpy(y, x, 2'f32)
    if not tryAxpy(y, x, 0'f32): failedAssertImpl("tryAxpy valid")
    if tryAxpy(y.toOpenArray(1, 5), y.toOpenArray(0, 4), 1'f32):
      failedAssertImpl("tryAxpy overlap must fail")
    if not tryAxpyWithin(y, 0, 0, 8, 0'f32): failedAssertImpl("tryAxpyWithin valid")
    if tryAxpyWithin(y, 1, 0, 5, 1'f32): failedAssertImpl("tryAxpyWithin overlap must fail")
    discard dotFast(x, y)
    discard dotOrdered(x, y)
    discard dotWide(x, y)
    blendV2(z, x, y, 2'f32)

  # 4. Packs & blocks (T3b + T5)
  assertNoAlloc:
    if data.tryGather(plan).isNone: failedAssertImpl("tryGather")
    var odd = false
    var inside = false
    var structuralHits = 0
    for _, part in text.activePacks(U8x16):
      let quote = part.eq(U8x16.splat(0x22'u8))
      let slash = part.eq(U8x16.splat(0x5C'u8))
      let punct = part.inSet([0x7B'u8, 0x7D'u8, 0x5B'u8, 0x5D'u8, 0x2C'u8, 0x3A'u8])
      let digits = part.inRange(0x30'u8, 0x39'u8)
      let fRes = oddRunFollowers(slash, odd)
      odd = fRes.carryOut
      let qUnescaped = quote and (not fRes.bits)
      let pRes = prefixXor(qUnescaped, inside)
      inside = pRes.carryOut
      structuralHits += (punct and (not pRes.bits)).countTrue + digits.countTrue
    if structuralHits <= 0: failedAssertImpl("expected T3b hits")

    let c = countBlocks(U8x16, data, v): v.eq(U8x16.zero)
    if c != data.len: failedAssertImpl("countBlocks")
    mapBlocks(U8x16, data, v): v + U8x16.splat(1'u8)
    mapBlocksInto(U8x16, scratch, data, v): v - U8x16.splat(1'u8)
    let kb = keepBlocks(U8x16, data, v): v.eq(U8x16.splat(1'u8))
    if kb != data.len: failedAssertImpl("keepBlocks")
    let pb = partitionBlocks(U8x16, data, scratch, v): v.eq(U8x16.splat(1'u8))
    if pb != data.len: failedAssertImpl("partitionBlocks")
    # Restore data to zeros
    mapBlocks(U8x16, data, v): v - U8x16.splat(1'u8)

proc main() =
  var data = default(array[257, byte])
  var scratch = default(array[257, byte])
  var x, y, z = default(array[65, float32])
  for i in 0 ..< x.len:
    x[i] = 1'f32
    y[i] = 2'f32
  let text = "  123,abcde\"tail,xyz"

  when not defined(nimNativeBackend):
    # Mandatory positive control: prove the wrapper sees actual Nimony allocations.
    let before = allocations()
    let control = newSeq[byte](data.len)
    if allocations() == before:
      failedAssertImpl("allocation positive control not observed")
    if control[0] != 0'u8: failedAssertImpl("unexpected control byte")

  checkNoAllocRegion(data, scratch, text, x, y, z)
  echo "t7_noalloc ok"

main()
