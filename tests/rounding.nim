import simdfony, std/[assertions, syncio, math]

# Compare representations rather than numeric equality so -0 is checked too.
template exercise(F, U, FV, UV, sign, inf, transition: untyped) {.untyped.} =
  block:
    for i in 0 ..< 4096:
      let lo = F(i)
      let hi = F(i + 1)
      let h = reinterpret(UV, splat(FV, lo + F(0.5)))[0]
      let exact = reinterpret(UV, splat(FV, lo))[0]
      let input = [h-U(1), h, h+U(1), (h-U(1)) or sign, h or sign, (h+U(1)) or sign, exact, exact or sign]
      let x = reinterpret(FV, load(UV, input, 0))
      let expectedRound = [lo, hi, hi, -lo, -hi, -hi, lo, -lo]
      let expectedFloor = [lo, lo, lo, -hi, -hi, -hi, lo, -lo]
      let expectedCeil = [hi, hi, hi, -lo, -lo, -lo, lo, -lo]
      assert all(eq(reinterpret(UV, round(x)), reinterpret(UV, load(FV, expectedRound, 0))))
      assert all(eq(reinterpret(UV, floor(x)), reinterpret(UV, load(FV, expectedFloor, 0))))
      assert all(eq(reinterpret(UV, ceil(x)), reinterpret(UV, load(FV, expectedCeil, 0))))
    let one = reinterpret(UV, splat(FV, F(1)))[0]
    let edges = [U(0), sign, U(1), sign or U(1), inf, sign or inf, inf-U(1), sign or (inf-U(1))]
    let y = reinterpret(FV, load(UV, edges, 0))
    let r = reinterpret(UV, round(y))
    let f = reinterpret(UV, floor(y))
    let c = reinterpret(UV, ceil(y))
    for j in 0 ..< 8:
      if j == 2:
        assert r[j] == 0 and f[j] == 0 and c[j] == one
      elif j == 3:
        assert r[j] == sign and f[j] == (sign or one) and c[j] == sign
      else:
        assert r[j] == edges[j] and f[j] == edges[j] and c[j] == edges[j]
    let maxTie = reinterpret(FV, splat(UV, transition - U(1)))
    assert reinterpret(UV, round(maxTie))[0] == transition
    assert reinterpret(UV, floor(maxTie))[0] == transition - U(2)
    let q = splat(FV, F(NaN))
    assert all(ne(round(q), round(q))) and all(ne(floor(q), floor(q))) and all(ne(ceil(q), ceil(q)))

exercise(float32, uint32, F32x8, U32x8, 0x80000000'u32, 0x7f800000'u32, 0x4b000000'u32)
exercise(float64, uint64, F64x8, U64x8, 0x8000000000000000'u64, 0x7ff0000000000000'u64, 0x4330000000000000'u64)
echo "rounding ok"
