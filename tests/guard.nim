import deps/userloops
import simdfony, simdfony/dispatch, std/[assertions, syncio]
{.compile: "guard.c".}
proc allocGuard(): ptr UncheckedArray[byte] {.importc: "sf_guard_alloc".}
proc freeGuard(p: ptr UncheckedArray[byte]) {.importc: "sf_guard_free".}
proc main() =
  let p = allocGuard()
  for n in 0 .. 256:
    var x = p.toOpenArray(256-n, 255)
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
    axpy(y, x, -1'f32)
    linear(y, 3'f32, 2'f32)
    for i in 0 ..< 64:
      if i < 64-n: assert dst[i] == 3'f32
      else: assert dst[i] == 5'f32
  freeGuard(q)
  freeGuard(p)
  echo "guard page ok"
main()
