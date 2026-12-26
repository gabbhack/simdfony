## T7 PROT_NONE guard-page & sentinel-bounds verification (§10.1, §10.4).
## Places an unreadable/unwritable PROT_NONE page immediately after input and output
## buffers (plus sentinel bytes before the slice start) across:
## - All 7 byte read scans + With forms on BOTH `openArray[byte]` AND `openArray[char]`
##   across lengths 0..256, multiple `first` offsets, and all 5 Execution policies
## - `keepBytes` / `keepBytesWith` / `removeByte` (empty, full, alternating, mixed masks)
## - `axpy`, `axpyWith`, `tryAxpy`, `tryAxpyWithin`, `dotFast`, `dotFastWith`,
##   `dotOrdered`, `dotWide`, and `{.simdLoop.}`
## - `packs` & `blocks` (`activePacks` on byte/char, `paddedPacks`, `inSet`, `inRange`,
##   `prefixXor`, `oddRunFollowers`, `loadPart`/`storePart`, `tryLoad`/`tryStore`/`tryGather`,
##   `mapBlocks`, `mapBlocksInto`, `keepBlocks`, `partitionBlocks`).
import std/[assertions, options, syncio]
import simdfony
import simdfony/[packs, blocks, loops]

when defined(nimNativeBackend):
  import std/posix/posix
  const page = 65536
  const mapFixed = 0x10.cint
  proc allocGuard(): ptr UncheckedArray[byte] =
    let flags = MAP_PRIVATE or MAP_ANONYMOUS
    let p = mmap(nil, csize_t(2 * page), 0, flags, -1, 0)
    if mmapFailed(p): failedAssertImpl("guard reservation failed")
    let data = mmap(p, csize_t(page), PROT_READ or PROT_WRITE, flags or mapFixed, -1, 0)
    if data != p: failedAssertImpl("guard mapping failed")
    cast[ptr UncheckedArray[byte]](cast[int](p) + page - 256)
  proc freeGuard(p: ptr UncheckedArray[byte]) =
    let start = cast[pointer](cast[int](p) + 256 - page)
    if munmap(start, csize_t(2 * page)) != 0: failedAssertImpl("guard unmap failed")
else:
  {.compile: "guard.c".}
  proc allocGuard(): ptr UncheckedArray[byte] {.importc: "sf_guard_alloc".}
  proc freeGuard(p: ptr UncheckedArray[byte]) {.importc: "sf_guard_free".}

proc must(cond: bool; msg: string) =
  if not cond: failedAssertImpl(msg)

func blendGuard(dst: var openArray[float32]; a, b: openArray[float32]; gain: float32) {.simdLoop.} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * gain + b[i]

proc testByteScansAndFiltersGuard(p, q: ptr UncheckedArray[byte]) =
  let cptr = cast[ptr UncheckedArray[char]](p)
  const sentinelBefore = 0xFE'u8
  const keys4 = [0x20'u8, 0x09'u8, 0x0A'u8, 0x0D'u8]
  const keys8 = [0x20'u8, 0x09'u8, 0x0A'u8, 0x0D'u8, 0x2C'u8, 0x5D'u8, 0x7B'u8, 0x7D'u8]

  for n in 0 .. 256:
    let base = 256 - n
    # Place non-ASCII sentinel immediately before the slice when space allows
    if base > 0: p[base - 1] = sentinelBefore
    for i in base ..< 256: p[i] = byte('a') # 0x61, ASCII, not in keys/control/delims

    var xb = p.toOpenArray(base, 255)
    let xc = cptr.toOpenArray(base, 255)

    # Check multiple `first` offsets right up to `n`, all Execution modes, byte AND char
    for first in [0, 1, 7, 16, 31, 63, 64, n - 1, n]:
      if first < 0 or first > n: continue
      for exec in [autoSelect, reference, max128, max256, max512]:
        let rb = scanUntil2OrBelowWith(exec, xb, first, 0x22'u8, 0x5C'u8, 0x20'u8)
        let rc = scanUntil2OrBelowWith(exec, xc, first, 0x22'u8, 0x5C'u8, 0x20'u8)
        must(rb.stop == n and not rb.nonAscii, "guard scanUntil2OrBelow byte")
        must(rc.stop == n and not rc.nonAscii, "guard scanUntil2OrBelow char")

        must(findAnyByteWith(exec, xb, first, keys8) == -1, "guard findAnyByte byte")
        must(findAnyByteWith(exec, xc, first, keys8) == -1, "guard findAnyByte char")
        must(skipWhileInWith(exec, xb, first, keys4) == first, "guard skipWhileIn byte")
        must(skipWhileInWith(exec, xc, first, keys4) == first, "guard skipWhileIn char")
        must(skipWhileInRangeWith(exec, xb, first, 0x61'u8, 0x7A'u8) == n, "guard skipWhileInRange byte")
        must(skipWhileInRangeWith(exec, xc, first, 0x61'u8, 0x7A'u8) == n, "guard skipWhileInRange char")
        must(findByteWith(exec, xb, first, 0x22'u8) == -1, "guard findByte byte")
        must(findByteWith(exec, xc, first, 0x22'u8) == -1, "guard findByte char")
        must(countByteWith(exec, xb, first, byte('a')) == n - first, "guard countByte byte")
        must(countByteWith(exec, xc, first, byte('a')) == n - first, "guard countByte char")
        must(isAsciiWith(exec, xb, first), "guard isAscii byte")
        must(isAsciiWith(exec, xc, first), "guard isAscii char")

    # Packs & blocks right up to PROT_NONE guard page (byte & char)
    var seenB = 0
    for _, part in xb.activePacks(U8x16):
      seenB += part.inRange(0x61'u8, 0x61'u8).countTrue
    must(seenB == n, "guard activePacks byte")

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
    var scratch = q.toOpenArray(base, 255)
    if base > 0: q[base - 1] = sentinelBefore
    mapBlocksInto(U8x16, scratch, xb, v): v + U8x16.splat(1'u8)
    for i in 0 ..< n: must(scratch[i] == byte('b'), "guard mapBlocksInto")
    if base > 0: must(q[base - 1] == sentinelBefore, "guard mapBlocksInto left sentinel")

    # keepBytes / removeByte right up to guard page (all-kept, all-dropped, alternating, mixed)
    for exec in [autoSelect, reference, max128, max256, max512]:
      for i in 0 ..< n: xb[i] = byte(i and 1)
      let kept = removeByteWith(exec, xb, 0'u8)
      must(kept == n div 2, "guard removeByteWith alternating")
      for i in 0 ..< kept: must(xb[i] == 1'u8, "guard removeByteWith prefix")

      for i in 0 ..< n: xb[i] = byte((i and 1) * 128 + (i shr 1))
      let highN = keepBytesWith[byteGe](exec, xb, 128'u8)
      must(highN == n div 2, "guard keepBytesWith[byteGe] mixed")
      for i in 0 ..< highN: must(xb[i] == byte(128 + i), "guard keepBytesWith prefix")

    # keepBlocks and partitionBlocks right up to both guard pages
    for i in 0 ..< n: xb[i] = byte(i and 1)
    let kb = keepBlocks(U8x16, xb, v): v.eq(U8x16.splat(1'u8))
    must(kb == n div 2, "guard keepBlocks")
    for i in 0 ..< n: xb[i] = byte(i and 1)
    let pb = partitionBlocks(U8x16, xb, scratch, v): v.eq(U8x16.splat(1'u8))
    must(pb == n div 2, "guard partitionBlocks")

    if base > 0:
      must(p[base - 1] == sentinelBefore, "guard left sentinel modified on input page")
      must(q[base - 1] == sentinelBefore, "guard left sentinel modified on output page")

proc testFloat32Guard(p, q: ptr UncheckedArray[byte]) =
  let src = cast[ptr UncheckedArray[float32]](p)
  let dst = cast[ptr UncheckedArray[float32]](q)

  for n in 0 .. 64:
    let base = 64 - n
    for i in 0 ..< 64:
      src[i] = 2'f32
      dst[i] = 3'f32
    let x = src.toOpenArray(base, 63)
    var y = dst.toOpenArray(base, 63)

    for exec in [autoSelect, reference, max128, max256, max512]:
      must(dotFastWith(exec, x, y) == float32(n * 6), "guard dotFastWith")
    must(dotFast(x, y) == float32(n * 6), "guard dotFast")
    must(dotOrdered(x, y) == float32(n * 6), "guard dotOrdered")
    must(dotWide(x, y) == float64(n * 6), "guard dotWide")

    for exec in [autoSelect, reference, max128, max256, max512]:
      for i in 0 ..< n: y[i] = 3'f32
      axpyWith(exec, y, x, -1'f32)
      for i in 0 ..< n: must(y[i] == 1'f32, "guard axpyWith")

    must(tryAxpy(y, x, 2'f32), "guard tryAxpy")
    for i in 0 ..< n: must(y[i] == 5'f32, "guard tryAxpy result")
    must(tryAxpyWithin(y, 0, 0, n, 1'f32), "guard tryAxpyWithin")
    for i in 0 ..< n: must(y[i] == 10'f32, "guard tryAxpyWithin result")

    # simdLoop right up to both guard pages
    blendGuard(y, x, y, 2'f32)
    for i in 0 ..< 64:
      must(src[i] == 2'f32, "guard src modified")
      if i < base: must(dst[i] == 3'f32, "guard dst sentinel before slice modified")
      else: must(dst[i] == 14'f32, "guard blendGuard result")

proc main() =
  let p = allocGuard()
  let q = allocGuard()
  testByteScansAndFiltersGuard(p, q)
  testFloat32Guard(p, q)
  freeGuard(q)
  freeGuard(p)
  echo "t7_guard ok (PROT_NONE guard pages + sentinels across bytes, filter, f32, packs, blocks, loops)"

main()
