## Check that public kernels run without heap allocations.
## On C builds: interposes malloc/calloc/realloc and mi_malloc/mi_calloc/mi_realloc
## with a mandatory `newSeq` positive control proving the hook observes Nimony heap allocs.
## On native builds: executes the identical `{.noinline.}` region so `tools/allocations.sh`
## can additionally verify zero allocator call instructions in disassembled native code.
import std/[assertions, options, syncio]
import simdfony
import simdfony/[utf8, packs, blocks, loops, fixed, half]

when not defined(nimNativeBackend):
  {.compile: "allocations.c".}
  {.
    passL:
      "-Wl,--wrap=mi_malloc,--wrap=mi_calloc,--wrap=mi_realloc,--wrap=malloc,--wrap=calloc,--wrap=realloc"
  .}
  proc allocations(): csize_t {.importc: "sf_allocations".}

  template assertNoAlloc(body: untyped) {.untyped.} =
    block:
      let before = allocations()
      body
      if allocations() != before:
        failedAssertImpl("Simdfony: unexpected heap allocation in kernel region")

else:
  template assertNoAlloc(body: untyped) {.untyped.} =
    block:
      body

when defined(simdfonyTestNativeNestedAlloc):
  proc nestedAllocHelper(n: int): int {.noinline.} =
    let tmp = newSeq[byte](n)
    tmp.len

func blendV2(
    dst: var openArray[float32], a, b: openArray[float32], gain: float32
) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * gain + b[i]

proc checkNoAllocRegion*(
    data, scratch: var openArray[byte],
    text: openArray[char],
    x, y, z: var openArray[float32],
) {.noinline.} =
  let plan = prepareGather([3, 0, 0, 2]).get

  when defined(simdfonyTestNativeNestedAlloc):
    if nestedAllocHelper(data.len) != data.len:
      failedAssertImpl("nested allocation control")

  # 1. Byte scans (byte + char/string, normal + With across all Execution policies)
  assertNoAlloc:
    for exec in [autoSelect, reference, max128, max256, max512]:
      let r1 = scanUntil2OrBelowWith(exec, data, 0, 0x22'u8, 0x5C'u8, 0x20'u8)
      let r2 = scanUntil2OrBelowWith(exec, text, 0, 0x22'u8, 0x5C'u8, 0x20'u8)
      if r1.stop != 0 or r2.stop != 11 or r2.nonAscii:
        failedAssertImpl("scanUntil2OrBelowWith")
      if findAnyByteWith(exec, data, 0, [0x2C'u8, 0x5D'u8]) != -1:
        failedAssertImpl("findAnyByteWith bytes")
      if findAnyByteWith(exec, text, 0, [0x2C'u8, 0x5D'u8]) != 5:
        failedAssertImpl("findAnyByteWith text")
      if skipWhileInWith(exec, text, 0, [0x20'u8, 0x09'u8, 0x0A'u8, 0x0D'u8]) != 2:
        failedAssertImpl("skipWhileInWith")
      if skipWhileInRangeWith(exec, text, 2, 0x30'u8, 0x39'u8) != 5:
        failedAssertImpl("skipWhileInRangeWith")
      if findByteWith(exec, data, 0, 2'u8) != -1:
        failedAssertImpl("findByteWith bytes")
      if findByteWith(exec, text, 0, 0x22'u8) != 11:
        failedAssertImpl("findByteWith text")
      if countByteWith(exec, data, 0, 0'u8) != data.len:
        failedAssertImpl("countByteWith bytes")
      if countByteWith(exec, text, 0, 0x20'u8) != 2:
        failedAssertImpl("countByteWith text")
      if not isAsciiWith(exec, data, 0):
        failedAssertImpl("isAsciiWith bytes")
      if not isAsciiWith(exec, text, 0):
        failedAssertImpl("isAsciiWith text")
    if not isValidUtf8(text) or
        not isValidUtf8(
          "Привет 🌍Привет 🌍Привет 🌍Привет 🌍"
        ):
      failedAssertImpl("isValidUtf8")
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
      if removeByteWith(exec, data, 1'u8) != data.len:
        failedAssertImpl("removeByteWith")
      if keepBytesWith[byteGe](exec, data, 0'u8) != data.len:
        failedAssertImpl("keepBytesWith")
    if removeByte(data, 1'u8) != data.len:
      failedAssertImpl("removeByte")
    if keepBytes[byteEq](data, 0'u8) != data.len:
      failedAssertImpl("keepBytes")

  # 3. Float32 slice kernels + try* (valid and error paths) + simdLoop
  assertNoAlloc:
    for exec in [autoSelect, reference, max128, max256, max512]:
      axpyWith(exec, y, x, 1'f32)
      discard dotFastWith(exec, x, y)
    axpy(y, x, 2'f32)
    if not tryAxpy(y, x, 0'f32):
      failedAssertImpl("tryAxpy")
    if tryAxpy(y.toOpenArray(1, 5), y.toOpenArray(0, 4), 1'f32):
      failedAssertImpl("tryAxpy overlap")
    if not tryAxpyWithin(y, 0, 0, 8, 0'f32):
      failedAssertImpl("tryAxpyWithin")
    if tryAxpyWithin(y, 1, 0, 5, 1'f32):
      failedAssertImpl("tryAxpyWithin overlap")
    discard dotFast(x, y)
    discard dotOrdered(x, y)
    discard dotWide(x, y)
    blendV2(z, x, y, 2'f32)

  # 4. Packs & blocks (T3b + T5)
  assertNoAlloc:
    if data.tryGather(plan).isNone:
      failedAssertImpl("tryGather")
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
    if structuralHits <= 0:
      failedAssertImpl("activePacks masks")

    let c = countBlocks(U8x16, data, v):
      v.eq(U8x16.zero)
    if c != data.len:
      failedAssertImpl("countBlocks")
    mapBlocks(U8x16, data, v):
      v + U8x16.splat(1'u8)
    mapBlocksInto(U8x16, scratch, data, v):
      v - U8x16.splat(1'u8)
    let kb = keepBlocks(U8x16, data, v):
      v.eq(U8x16.splat(1'u8))
    if kb != data.len:
      failedAssertImpl("keepBlocks")
    let pb = partitionBlocks(U8x16, data, scratch, v):
      v.eq(U8x16.splat(1'u8))
    if pb != data.len:
      failedAssertImpl("partitionBlocks")
    # Restore data to zeros
    mapBlocks(U8x16, data, v):
      v - U8x16.splat(1'u8)

  # 5. Fixed-width backends, including the scalar tail.
  assertNoAlloc:
    if U8x16.findByte(data, 1'u8) != -1:
      failedAssertImpl("fixed.findByte")
    if U8x16.countByte(data, 0'u8) != data.len:
      failedAssertImpl("fixed.countByte")
    if not U8x16.isAscii(data):
      failedAssertImpl("fixed.isAscii")
    let expected = y[0] + 1'f32
    F32x4.axpy(y, x, 1'f32)
    if F32x4.dot(x, y) != expected * float32(x.len):
      failedAssertImpl("fixed.axpy or dot")

  # 6. Half conversions and arithmetic into caller-owned buffers.
  assertNoAlloc:
    var a, b, d = default(array[65, uint16])
    toHalfBitsInto(a, x)
    toHalfBitsInto(b, x)
    addHalfInto(d, a, b)
    if d[0] != toHalfBits(2'f32):
      failedAssertImpl("addHalfInto")
    subHalfInto(d, a, b)
    if d[0] != 0'u16:
      failedAssertImpl("subHalfInto")
    mulHalfInto(d, a, b)
    if d[0] != a[0]:
      failedAssertImpl("mulHalfInto")
    divHalfInto(d, a, b)
    fromHalfBitsInto(z, d)
    if z[^1] != 1'f32:
      failedAssertImpl("divHalfInto or fromHalfBitsInto")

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
    if control[0] != 0'u8:
      failedAssertImpl("unexpected control byte")

  checkNoAllocRegion(data, scratch, text, x, y, z)
  echo "t7_noalloc ok"

main()
