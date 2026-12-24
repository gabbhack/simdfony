# Included only by dispatch; the CPU-checked target branches own these calls.
# This file has no exported declaration. C accepts const void* for the two
# concrete pack widths. No user-supplied pointer or block count.
func mask32(a, b: ptr U8x32; ge: cint): uint64 {.importc: "sf_mask32", header: "${path}/targets.h".}
func mask64(a, b: ptr U8x64; ge: cint): uint64 {.importc: "sf_mask64", header: "${path}/targets.h".}

func dot32(x, y: ptr float32; blocks: csize_t): float32 {.importc: "sf_dot32", header: "${path}/targets.h".}
func dot64(x, y: ptr float32; blocks: csize_t): float32 {.importc: "sf_dot64", header: "${path}/targets.h".}

template wideDot(V, x, y, product: untyped): float32 {.untyped.} =
  block:
    if x.len != y.len: failedAssertImpl("Simdfony: dot length mismatch")
    let width = lanes(V)
    let blocks = x.len div width
    var sum = 0'f32
    if blocks != 0: sum = product(addr x[0], addr y[0], csize_t(blocks))
    for i in blocks * width ..< x.len: sum = sum + x[i] * y[i]
    sum

# Reuse the portable loop. The comparison and the whole surrounding loop
# have the same target, allowing the C optimizer to inline the helper.
template comparison(a, b, format, cmp, ge: untyped): untyped {.untyped.} =
  let x: format = a
  let y: format = b
  fromBitMask(format, cmp(addr x, addr y, ge))
template eq32(a, b: untyped): untyped {.untyped.} = comparison(a, b, U8x32, mask32, 0)
template eq64(a, b: untyped): untyped {.untyped.} = comparison(a, b, U8x64, mask64, 0)
template ge32(a, b: untyped): untyped {.untyped.} = comparison(a, b, U8x32, mask32, 1)
template ge64(a, b: untyped): untyped {.untyped.} = comparison(a, b, U8x64, mask64, 1)

template dotMid(x, y: untyped): untyped {.untyped.} = wideDot(F32x8, x, y, dot32)
template dotWide(x, y: untyped): untyped {.untyped.} = wideDot(F32x16, x, y, dot64)
