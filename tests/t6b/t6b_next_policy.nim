## T6b NEXT amd64 form-validity and cost policy verification (§3.2, §3.3, §8).
## Under -d:simdfonyNextAmd64Policy on NEXT amd64 native:
## - 0..2 distinct read slices (including literals, six, horner) take single indexed body.
## - 3+ distinct read slices (a*b+c, a*b-c, permutations, readsDst+2 inputs, 4 inputs)
##   take fixed blocks with padded tail and emit ZERO broken indexed body.
import simdfony/loops, simdfony/execution, std/[assertions, syncio]

# --- 0..2 distinct read slices (allowed on NEXT amd64 native indexed) ---

func constant*(dst: var openArray[float32]) {.simdLoopWith(constantWith).} =
  for i in 0 ..< dst.len:
    dst[i] = 3.25'f32

func offset*(dst: var openArray[float32], k: float32) {.simdLoopWith(offsetWith).} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i] * k + 3.25'f32

func six*(
    x: var openArray[float32], a, b, c, d, e, f: float32
) {.simdLoopWith(sixWith).} =
  for i in 0 ..< x.len:
    x[i] = x[i] + a + b + c + d + e + f

func horner*(
    x: var openArray[float32], a, b, c, d, e: float32
) {.simdLoopWith(hornerWith).} =
  for i in 0 ..< x.len:
    x[i] = (((a * x[i] + b) * x[i] + c) * x[i] + d) * x[i] + e

func blend*(
    dst: var openArray[float32], a, b: openArray[float32], gain: float32
) {.simdLoopWith(blendWith).} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * gain + b[i]

# --- 3+ distinct read slices (conservatively fixed + padded tail on unpatched NEXT amd64) ---

func triplePlus*(
    dst: var openArray[float32], a, b, c: openArray[float32]
) {.simdLoopWith(triplePlusWith).} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * b[i] + c[i]

func tripleMinus*(
    dst: var openArray[float32], a, b, c: openArray[float32]
) {.simdLoopWith(tripleMinusWith).} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * b[i] - c[i]

func triplePerm1*(
    dst: var openArray[float32], a, b, c: openArray[float32]
) {.simdLoopWith(triplePerm1With).} =
  for i in 0 ..< dst.len:
    dst[i] = c[i] + a[i] * b[i]

func triplePerm2*(
    dst: var openArray[float32], a, b, c: openArray[float32]
) {.simdLoopWith(triplePerm2With).} =
  for i in 0 ..< dst.len:
    dst[i] = b[i] * c[i] - a[i]

func readsDstTwoInputs*(
    dst: var openArray[float32], a, b: openArray[float32]
) {.simdLoopWith(readsDstTwoInputsWith).} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i] + a[i] * b[i]

func fourInputs*(
    dst: var openArray[float32], a, b, c, d: openArray[float32]
) {.simdLoopWith(fourInputsWith).} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * b[i] + c[i] * d[i]

func fourInputsReadsDst*(
    dst: var openArray[float32], a, b, c: openArray[float32]
) {.simdLoopWith(fourInputsReadsDstWith).} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i] + a[i] * b[i] - c[i]

# Keep literal broadcasts out of fixture setup on native arm64 (§3.1).
# The simdLoop expressions themselves still exercise literals and three inputs.
proc fillFixture(dst: var openArray[float32], value: float32) {.noinline.} =
  for i in 0 ..< dst.len:
    dst[i] = value

proc runChecks() =
  var a, b, c, d, dst = default(array[260, float32])
  for i in 0 ..< a.len:
    a[i] = float32(i mod 17 - 8)
    b[i] = float32((i mod 5) + 1)
    c[i] = float32((i mod 11) - 5)
    d[i] = float32((i mod 7) - 3)

  for exec in [autoSelect, reference, max128, max256, max512]:
    for n in [0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 31, 32, 33, 63, 64, 65, 129, 257]:
      fillFixture(dst, -99'f32)
      var ds = dst.toOpenArray(1, n)
      let sa = a.toOpenArray(1, n)
      let sb = b.toOpenArray(1, n)
      let sc = c.toOpenArray(1, n)
      let sd = d.toOpenArray(1, n)

      constantWith(exec, ds)
      assert dst[0] == -99'f32 and dst[n + 1] == -99'f32
      for i in 0 ..< n:
        assert ds[i] == 3.25'f32

      offsetWith(exec, ds, 2'f32)
      for i in 0 ..< n:
        assert ds[i] == 9.75'f32

      sixWith(exec, ds, 1'f32, 2'f32, 3'f32, 4'f32, 5'f32, 6'f32)
      for i in 0 ..< n:
        assert ds[i] == 30.75'f32

      fillFixture(ds, 21'f32)
      hornerWith(exec, ds, 1'f32, 2'f32, 3'f32, 4'f32, 5'f32)
      for i in 0 ..< n:
        assert ds[i] == 214415'f32

      blendWith(exec, ds, sa, sb, 2'f32)
      for i in 0 ..< n:
        assert ds[i] == sa[i] * 2'f32 + sb[i]

      triplePlusWith(exec, ds, sa, sb, sc)
      for i in 0 ..< n:
        assert ds[i] == sa[i] * sb[i] + sc[i]

      tripleMinusWith(exec, ds, sa, sb, sc)
      for i in 0 ..< n:
        assert ds[i] == sa[i] * sb[i] - sc[i]

      triplePerm1With(exec, ds, sa, sb, sc)
      for i in 0 ..< n:
        assert ds[i] == sc[i] + sa[i] * sb[i]

      triplePerm2With(exec, ds, sa, sb, sc)
      for i in 0 ..< n:
        assert ds[i] == sb[i] * sc[i] - sa[i]

      for i in 0 ..< n:
        ds[i] = float32(i mod 13)
      readsDstTwoInputsWith(exec, ds, sa, sb)
      for i in 0 ..< n:
        assert ds[i] == float32(i mod 13) + sa[i] * sb[i]

      fourInputsWith(exec, ds, sa, sb, sc, sd)
      for i in 0 ..< n:
        assert ds[i] == sa[i] * sb[i] + sc[i] * sd[i]

      for i in 0 ..< n:
        ds[i] = float32(i mod 13)
      fourInputsReadsDstWith(exec, ds, sa, sb, sc)
      for i in 0 ..< n:
        assert ds[i] == float32(i mod 13) + sa[i] * sb[i] - sc[i]

      # Exact aliasing (dst == a == b == c)
      for i in 0 ..< n:
        ds[i] = float32((i mod 9) - 4)
      triplePlusWith(exec, ds, ds, ds, ds)
      for i in 0 ..< n:
        let v = float32((i mod 9) - 4)
        assert ds[i] == v * v + v

      assert dst[0] == -99'f32 and dst[n + 1] == -99'f32

runChecks()
echo "t6b next policy ok"
