import deps/userloops, simdfony/experimental
import simdfony, simdfony/dispatch, simdfony/multiversion, std/[assertions, syncio, options]
when defined(nimNativeBackend):
  import std/posix/posix
  # A multiple of the page size on Linux amd64 and arm64. Keep the second
  # half reserved with PROT_NONE even when a second guard is allocated.
  const page = 65536
  const mapFixed = 0x10.cint # MAP_FIXED: only replace pages we just reserved
  proc allocGuard(): ptr UncheckedArray[byte] =
    let flags = MAP_PRIVATE or MAP_ANONYMOUS
    let p = mmap(nil, csize_t(2*page), 0, flags, -1, 0)
    if mmapFailed(p): failedAssertImpl("guard reservation failed")
    let data = mmap(p, csize_t(page), PROT_READ or PROT_WRITE, flags or mapFixed, -1, 0)
    if data != p: failedAssertImpl("guard mapping failed")
    cast[ptr UncheckedArray[byte]](cast[int](p) + page - 256)
  proc freeGuard(p: ptr UncheckedArray[byte]) =
    let start = cast[pointer](cast[int](p) + 256 - page)
    if munmap(start, csize_t(2*page)) != 0: failedAssertImpl("guard unmap failed")
else:
  {.compile: "guard.c".}
  proc allocGuard(): ptr UncheckedArray[byte] {.importc: "sf_guard_alloc".}
  proc freeGuard(p: ptr UncheckedArray[byte]) {.importc: "sf_guard_free".}

proc readPacks[N: static[int]](xs: openArray[byte]; V: typedesc[Pack[N, byte]]) =
  var n = 0
  for start, v, active in xs.packs(V):
    assert start == n
    inc n, (v.eq(V.zero) and active).countTrue
  assert n == xs.len
  var valid = 0
  for part in xs.activePacks(V):
    inc valid, (not part.ne(V.zero)).countTrue
  assert valid == xs.len

func blend(dst: var openArray[float32]; a, b: openArray[float32]; gain: float32) {.simdLoop.} =
  for i in 0 ..< dst.len: dst[i] = a[i] * gain + b[i]

func highBytes(xs: var openArray[byte]): int {.simdFilter.} =
  for v in xs: keep v >= 128'u8

proc main() =
  let p = allocGuard()
  for n in 0 .. 256:
    var x = p.toOpenArray(256-n, 255)
    readPacks(x, Pack[3, byte])
    readPacks(x, U8x16)
    readPacks(x, U8x64)
    assert U8x64.tryLoad(x, n-63).isNone
    assert not x.tryStore(n-63, U8x64.iota)
    assert Pack[2, byte].tryGather(x, [0, n]).isNone
    assert x.tryGather(prepareGather([0, n]).get).isNone
    simdMap(Pack[3, byte], x, v): v + Pack[3, byte].splat(1'u8)
    assert countByte(x, 1'u8) == n
    simdMap(U8x64, x, v): v - U8x64.splat(1'u8)
    assert findByte(x, 1'u8) == -1
    assert countByte(x, 0'u8) == n
    assert isAscii(x)
    assert findByte(avx2, x, 1'u8) == -1
    assert countByte(avx512, x, 0'u8) == n
    assert isAscii(avx512, x)
    let part = loadPart(U8x64, x, 0)
    assert part.count == min(64, n)
    storePart(x, 0, part.value, part.count)
    if n >= 64:
      assert all(eq(load(U8x64, x, n-64), zero(U8x64)))
      store(x, n-64, zero(U8x64))
    # No vector tail may cross the unreadable page. Exercise empty/full,
    # mixed and tail-only selections on all alignments, then restore zeros.
    assert x.removeByte(1'u8) == n
    assert x.removeByte(0'u8) == 0
    for i in 0 ..< n: x[i] = byte(i mod 2)
    let kept = x.removeByte(0'u8)
    assert kept == n div 2
    for i in 0 ..< kept: assert x[i] == 1
    for i in 0 ..< n: x[i] = byte(i)
    let highCount = highBytes(x)
    assert highCount == max(0, n-128)
    for i in 0 ..< highCount: assert x[i] == byte(i+128)
    # Mixed masks right up to the guard, including the first 64-byte block.
    for i in 0 ..< n: x[i] = byte((i mod 2)*128 + i div 2)
    assert highBytes(x) == n div 2
    for i in 0 ..< n div 2: assert x[i] == byte(128+i)
    for i in 0 ..< n: x[i] = 0
  let q = allocGuard()
  let src = cast[ptr UncheckedArray[float32]](p)
  let dst = cast[ptr UncheckedArray[float32]](q)
  for n in 0 .. 64:
    for i in 0 ..< 64:
      src[i] = 2'f32
      dst[i] = 3'f32
    let x = src.toOpenArray(64-n, 63)
    var y = dst.toOpenArray(64-n, 63)
    assert dot(x, y) == float32(n * 6)
    assert dot(avx2, x, y) == float32(n * 6)
    assert dot(avx512, x, y) == float32(n * 6)
    axpy(y, x, -1'f32)
    linear(y, 3'f32, 2'f32)
    for i in 0 ..< 64:
      if i < 64-n: assert dst[i] == 3'f32
      else: assert dst[i] == 5'f32
    # Both reads and the exact-alias write end at an unreadable page.
    blend(y, x, y, 2'f32)
    for i in 0 ..< 64:
      assert src[i] == 2'f32
      if i < 64-n: assert dst[i] == 3'f32
      else: assert dst[i] == 9'f32
  freeGuard(q)
  freeGuard(p)
  echo "guard page ok"
main()
