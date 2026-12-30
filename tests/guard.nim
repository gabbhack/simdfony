## T7 PROT_NONE guard-page & sentinel-bounds verification (§10.1, §10.4).
## Places an unreadable/unwritable PROT_NONE page immediately after input and output
## buffers (plus sentinel bytes before the slice start) across:
## - All 7 byte read scans on BOTH `openArray[byte]` AND `openArray[char]`
##   across lengths 0..257 and larger boundaries, multiple offsets, and all 5 Execution policies
## - `keepBytes` / `keepBytesWith` / `removeByte` (empty, full, alternating, mixed masks)
## - `axpy`, `axpyWith`, `tryAxpy`, `tryAxpyWithin`, `dotFast`, `dotFastWith`,
##   `dotOrdered`, `dotWide`, and `{.simdLoop.}`
## - All five `fixed` kernels, half conversions and arithmetic
## - `packs` & `blocks` (`activePacks` on byte/char, `paddedPacks`, `inSet`, `inRange`,
##   `prefixXor`, `oddRunFollowers`, `loadPart`/`storePart`, `tryLoad`/`tryStore`/`tryGather`,
##   `mapBlocks`, `mapBlocksInto`, `keepBlocks`, `partitionBlocks`).
import std/[assertions, options, syncio]
import simdfony
import simdfony/[utf8, packs, blocks, fixed, half, loops]

const
  maxLength = 1025
  guardBytes = (maxLength + 1) * sizeof(float32) # include a left sentinel
  floatCapacity = guardBytes div sizeof(float32)
  halfCapacity = guardBytes div sizeof(uint16)

iterator guardLengths(): int =
  for n in 0 .. 257:
    yield n
  for n in [511, 512, 513, 521, 1023, 1024, maxLength]:
    yield n

when defined(nimNativeBackend):
  import std/posix/posix
  const page = 65536
  const mapFixed = 0x10.cint
  proc allocGuard(bytes: csize_t): ptr UncheckedArray[byte] =
    if bytes > csize_t(page):
      failedAssertImpl("guard request exceeds the native data page")
    let flags = MAP_PRIVATE or MAP_ANONYMOUS
    let p = mmap(nil, csize_t(2 * page), 0, flags, -1, 0)
    if mmapFailed(p):
      failedAssertImpl("guard reservation failed")
    let data = mmap(p, csize_t(page), PROT_READ or PROT_WRITE, flags or mapFixed, -1, 0)
    if data != p:
      failedAssertImpl("guard mapping failed")
    cast[ptr UncheckedArray[byte]](cast[int](p) + page - int(bytes))

  proc freeGuard(p: ptr UncheckedArray[byte], bytes: csize_t) =
    let start = cast[pointer](cast[int](p) + int(bytes) - page)
    if munmap(start, csize_t(2 * page)) != 0:
      failedAssertImpl("guard unmap failed")

else:
  {.compile: "guard.c".}
  proc allocGuard(
    bytes: csize_t
  ): ptr UncheckedArray[byte] {.importc: "sf_guard_alloc".}

  proc freeGuard(
    p: ptr UncheckedArray[byte], bytes: csize_t
  ) {.importc: "sf_guard_free".}

proc must(cond: bool, msg: string) =
  if not cond:
    failedAssertImpl(msg)

func blendGuard(
    dst: var openArray[float32], a, b: openArray[float32], gain: float32
) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * gain + b[i]

proc testByteScansAndFiltersGuard(p, q: ptr UncheckedArray[byte]) =
  let cptr = cast[ptr UncheckedArray[char]](p)
  const sentinelBefore = 0xFE'u8
  const keys4 = [0x20'u8, 0x09'u8, 0x0A'u8, 0x0D'u8]
  const keys8 = [0x20'u8, 0x09'u8, 0x0A'u8, 0x0D'u8, 0x2C'u8, 0x5D'u8, 0x7B'u8, 0x7D'u8]

  for n in guardLengths():
    let base = guardBytes - n
    p[base - 1] = sentinelBefore
    for i in base ..< guardBytes:
      p[i] = byte('a')

    var xb = p.toOpenArray(base, guardBytes - 1)
    let xc = cptr.toOpenArray(base, guardBytes - 1)

    must(isValidUtf8(xc), "guard UTF-8 ASCII")
    if n > 0:
      xb[n - 1] = 0xc2'u8
      must(not isValidUtf8(xc), "guard UTF-8 truncated")
      xb[n - 1] = byte('a')

    must(U8x16.findByte(xb, 0x22'u8) == -1, "guard fixed findByte")
    must(U8x16.countByte(xb, byte('a')) == n, "guard fixed countByte")
    must(U8x16.isAscii(xb), "guard fixed isAscii")

    # Check multiple `first` offsets right up to `n`, all Execution modes, byte AND char
    for first in [0, 1, 7, 16, 31, 63, 64, n - 1, n]:
      if first < 0 or first > n:
        continue
      for exec in [autoSelect, reference, max128, max256, max512]:
        let rb = scanUntil2OrBelowWith(exec, xb, first, 0x22'u8, 0x5C'u8, 0x20'u8)
        let rc = scanUntil2OrBelowWith(exec, xc, first, 0x22'u8, 0x5C'u8, 0x20'u8)
        must(rb.stop == n and not rb.nonAscii, "guard scanUntil2OrBelow byte")
        must(rc.stop == n and not rc.nonAscii, "guard scanUntil2OrBelow char")

        must(findAnyByteWith(exec, xb, first, keys8) == -1, "guard findAnyByte byte")
        must(findAnyByteWith(exec, xc, first, keys8) == -1, "guard findAnyByte char")
        must(skipWhileInWith(exec, xb, first, keys4) == first, "guard skipWhileIn byte")
        must(skipWhileInWith(exec, xc, first, keys4) == first, "guard skipWhileIn char")
        must(
          skipWhileInRangeWith(exec, xb, first, 0x61'u8, 0x7A'u8) == n,
          "guard skipWhileInRange byte",
        )
        must(
          skipWhileInRangeWith(exec, xc, first, 0x61'u8, 0x7A'u8) == n,
          "guard skipWhileInRange char",
        )
        must(findByteWith(exec, xb, first, 0x22'u8) == -1, "guard findByte byte")
        must(findByteWith(exec, xc, first, 0x22'u8) == -1, "guard findByte char")
        must(
          countByteWith(exec, xb, first, byte('a')) == n - first, "guard countByte byte"
        )
        must(
          countByteWith(exec, xc, first, byte('a')) == n - first, "guard countByte char"
        )
        must(isAsciiWith(exec, xb, first), "guard isAscii byte")
        must(isAsciiWith(exec, xc, first), "guard isAscii char")

    # Packs & blocks right up to PROT_NONE guard page (byte & char)
    var seenB = 0
    for _, part in xb.activePacks(U8x16):
      seenB += part.inRange(0x61'u8, 0x61'u8).countTrue
    must(seenB == n, "guard activePacks byte")

    var padded = 0
    for offset, pack, active in xb.paddedPacks(U8x64):
      must(
        offset == padded and active.countTrue == min(64, n - offset),
        "guard paddedPacks domain",
      )
      for i in 0 ..< 64:
        must(
          pack[i] == (if offset + i < n: byte('a') else: 0'u8),
          "guard paddedPacks value",
        )
      padded += active.countTrue
    must(padded == n, "guard paddedPacks count")

    var seenC = 0
    var carry = false
    for _, part in xc.activePacks(U8x64):
      let m = part.inSet([byte('a')])
      let pr = prefixXor(m, carry)
      carry = pr.carryOut
      discard oddRunFollowers(m, false)
      seenC += m.countTrue
    must(seenC == n and carry == ((n and 1) == 1), "guard activePacks char + T3b")

    must(U8x64.tryLoad(xb, n - 63).isNone, "guard tryLoad past end")
    must(not xb.tryStore(n - 63, U8x64.iota), "guard tryStore past end")
    must(Pack[2, byte].tryGather(xb, [0, n]).isNone, "guard tryGather past end")
    let part = U8x64.loadPart(xb, 0)
    must(part.count == min(64, n), "guard loadPart")
    xb.storePart(0, part.value, part.count)

    # mapBlocksInto and partitionBlocks with output/scratch ending at second guard page `q`
    var scratch = q.toOpenArray(base, guardBytes - 1)
    q[base - 1] = sentinelBefore
    mapBlocksInto(U8x16, scratch, xb, v):
      v + U8x16.splat(1'u8)
    for i in 0 ..< n:
      must(scratch[i] == byte('b'), "guard mapBlocksInto")
    must(q[base - 1] == sentinelBefore, "guard mapBlocksInto left sentinel")
    mapBlocks(U8x16, scratch, v):
      v + U8x16.splat(1'u8)
    for i in 0 ..< n:
      must(scratch[i] == byte('c'), "guard mapBlocks")

    # keepBytes / removeByte right up to guard page (all-kept, all-dropped, alternating, mixed)
    must(keepBytes[byteGe](xb, byte('a')) == n, "guard keepBytes all")
    must(removeByte(xb, byte('a')) == 0, "guard removeByte all")
    for exec in [autoSelect, reference, max128, max256, max512]:
      for i in 0 ..< n:
        xb[i] = byte(i and 1)
      let kept = removeByteWith(exec, xb, 0'u8)
      must(kept == n div 2, "guard removeByteWith alternating")
      for i in 0 ..< kept:
        must(xb[i] == 1'u8, "guard removeByteWith prefix")

      for i in 0 ..< n:
        xb[i] = byte((i and 1) * 128 + ((i shr 1) and 127))
      let highN = keepBytesWith[byteGe](exec, xb, 128'u8)
      must(highN == n div 2, "guard keepBytesWith[byteGe] mixed")
      for i in 0 ..< highN:
        must(xb[i] == byte(128 + (i and 127)), "guard keepBytesWith prefix")

    # keepBlocks and partitionBlocks right up to both guard pages
    for i in 0 ..< n:
      xb[i] = byte(i and 1)
    let kb = keepBlocks(U8x16, xb, v):
      v.eq(U8x16.splat(1'u8))
    must(kb == n div 2, "guard keepBlocks")
    for i in 0 ..< n:
      xb[i] = byte(i and 1)
    let pb = partitionBlocks(U8x16, xb, scratch, v):
      v.eq(U8x16.splat(1'u8))
    must(pb == n div 2, "guard partitionBlocks")

    must(p[base - 1] == sentinelBefore, "guard left sentinel modified on input page")
    must(q[base - 1] == sentinelBefore, "guard left sentinel modified on output page")

# A parameterized fill avoids the PIN native backend's float32 literal splat bug.
proc fillF32(dst: var openArray[float32], value: float32) {.noinline.} =
  for i in 0 ..< dst.len:
    dst[i] = value

proc testFloat32Guard(p, q: ptr UncheckedArray[byte]) =
  const srcBefore = -999'f32
  const dstBefore = -777'f32
  var src = cast[ptr UncheckedArray[float32]](p).toOpenArray(0, floatCapacity - 1)
  var dst = cast[ptr UncheckedArray[float32]](q).toOpenArray(0, floatCapacity - 1)

  for n in guardLengths():
    let base = floatCapacity - n
    fillF32(src, srcBefore)
    fillF32(dst, dstBefore)
    var x = src.toOpenArray(base, floatCapacity - 1)
    var y = dst.toOpenArray(base, floatCapacity - 1)
    fillF32(x, 2'f32)
    fillF32(y, 3'f32)

    for exec in [autoSelect, reference, max128, max256, max512]:
      must(dotFastWith(exec, x, y) == float32(n * 6), "guard dotFastWith")
    must(dotFast(x, y) == float32(n * 6), "guard dotFast")
    must(dotOrdered(x, y) == float32(n * 6), "guard dotOrdered")
    must(dotWide(x, y) == float64(n * 6), "guard dotWide")
    must(F32x4.dot(x, y) == float32(n * 6), "guard fixed dot")
    F32x4.axpy(y, x, 2'f32)
    for i in 0 ..< n:
      must(y[i] == 7'f32, "guard fixed axpy")
    axpy(y, x, -2'f32)
    for i in 0 ..< n:
      must(y[i] == 3'f32, "guard axpy")

    for exec in [autoSelect, reference, max128, max256, max512]:
      fillF32(y, 3'f32)
      axpyWith(exec, y, x, -1'f32)
      for i in 0 ..< n:
        must(y[i] == 1'f32, "guard axpyWith")

    must(tryAxpy(y, x, 2'f32), "guard tryAxpy")
    for i in 0 ..< n:
      must(y[i] == 5'f32, "guard tryAxpy result")
    must(tryAxpyWithin(y, 0, 0, n, 1'f32), "guard tryAxpyWithin")
    for i in 0 ..< n:
      must(y[i] == 10'f32, "guard tryAxpyWithin result")

    # simdLoop right up to both guard pages
    blendGuard(y, x, y, 2'f32)
    for i in 0 ..< base:
      must(
        src[i] == srcBefore and dst[i] == dstBefore,
        "guard float left sentinel modified",
      )
    for i in 0 ..< n:
      must(x[i] == 2'f32, "guard src modified")
      must(y[i] == 14'f32, "guard blendGuard result")

proc testHalfGuard(p, q, r: ptr UncheckedArray[byte]) =
  let a = cast[ptr UncheckedArray[uint16]](p)
  let b = cast[ptr UncheckedArray[uint16]](q)
  let outBits = cast[ptr UncheckedArray[uint16]](r)
  let floats = cast[ptr UncheckedArray[float32]](q)
  for n in guardLengths():
    let h = halfCapacity - n
    let f = floatCapacity - n
    a[h - 1] = 0xDEAD'u16
    outBits[h - 1] = 0xCAFE'u16
    floats[f - 1] = -99'f32
    for i in h ..< halfCapacity:
      a[i] = 0x4200'u16 # 3.0
    let x = a.toOpenArray(h, halfCapacity - 1)
    var dst = outBits.toOpenArray(h, halfCapacity - 1)
    var values = floats.toOpenArray(f, floatCapacity - 1)
    fromHalfBitsInto(values, x)
    for i in 0 ..< n:
      must(values[i] == 3'f32, "guard fromHalfBitsInto")
    must(floats[f - 1] == -99'f32, "guard fromHalfBitsInto sentinel")
    toHalfBitsInto(dst, values)
    for i in 0 ..< n:
      must(dst[i] == 0x4200'u16, "guard toHalfBitsInto")

    # Reuse the float page for the second half input.
    b[h - 1] = 0xBEEF'u16
    for i in h ..< halfCapacity:
      b[i] = 0x4000'u16 # 2.0
    let y = b.toOpenArray(h, halfCapacity - 1)
    addHalfInto(dst, x, y)
    for i in 0 ..< n:
      must(dst[i] == 0x4500'u16, "guard addHalfInto")
    subHalfInto(dst, x, y)
    for i in 0 ..< n:
      must(dst[i] == 0x3C00'u16, "guard subHalfInto")
    mulHalfInto(dst, x, y)
    for i in 0 ..< n:
      must(dst[i] == 0x4600'u16, "guard mulHalfInto")
    divHalfInto(dst, x, y)
    for i in 0 ..< n:
      must(dst[i] == 0x3E00'u16, "guard divHalfInto")
    must(
      a[h - 1] == 0xDEAD'u16 and b[h - 1] == 0xBEEF'u16 and outBits[h - 1] == 0xCAFE'u16,
      "guard half left sentinel",
    )

proc main() =
  const bytes = csize_t(guardBytes)
  let p = allocGuard(bytes)
  let q = allocGuard(bytes)
  let r = allocGuard(bytes)
  testByteScansAndFiltersGuard(p, q)
  testFloat32Guard(p, q)
  testHalfGuard(p, q, r)
  freeGuard(r, bytes)
  freeGuard(q, bytes)
  freeGuard(p, bytes)
  echo "t7_guard ok (PROT_NONE + sentinels across bytes, filter, f32, packs, blocks, loops, fixed, half)"

main()
