## Differential test for simdLoop / simdLoopWith against a single-element
## noinline scalar oracle across 16 diverse expressions (within & above PIN
## native budget, unary -, + - * /, literals, readsDst, multi-input, aliasing).
import simdfony/loops, simdfony/execution, std/[assertions, syncio]

template verifyExpr(label, oracle, kernel, kernelWith: untyped) {.untyped.} =
  block:
    var x, y, z, before, after = default(array[259, float32])
    for i in 0 ..< x.len:
      x[i] = float32(i mod 9 - 4)
      y[i] = float32(1 shl (i mod 3))
      z[i] = float32(3 - i mod 7)
      before[i] = float32(1 shl ((i + 1) mod 3))
    for n in 0 .. 257:
      if n > 65 and n notin 127 .. 129 and n < 255:
        continue
      for exec in [autoSelect, reference, max128, max256, max512]:
        for same in [false, true]:
          after = before
          var d = after.toOpenArray(1, n)
          if exec == autoSelect:
            if same:
              kernel(d, d, d, d, 2'f32)
            else:
              kernel(
                d, x.toOpenArray(1, n), y.toOpenArray(1, n), z.toOpenArray(1, n), 2'f32
              )
          else:
            if same:
              kernelWith(exec, d, d, d, d, 2'f32)
            else:
              kernelWith(
                exec,
                d,
                x.toOpenArray(1, n),
                y.toOpenArray(1, n),
                z.toOpenArray(1, n),
                2'f32,
              )
          if after[0] != before[0] or after[n + 1] != before[n + 1]:
            failedAssertImpl("generated loop overrun: " & label)
          for i in 1 .. n:
            let want =
              if same:
                oracle(before, before, before, before, 2'f32, i)
              else:
                oracle(before, x, y, z, 2'f32, i)
            if after[i] != want:
              echo "n=",
                n,
                " i=",
                i,
                " exec=",
                exec,
                " aliased=",
                same,
                " got=",
                after[i],
                " want=",
                want
              failedAssertImpl("generated loop mismatch: " & label)

# --- 8 expressions within PIN native budget (<= 5, no literals) ---
func o0(d, a, b, c: openArray[float32], gain: float32, i: int): float32 {.noinline.} =
  a[i] * gain + b[i]
func k0(
    d: var openArray[float32], a, b, c: openArray[float32], gain: float32
) {.simdLoopWith(kw0).} =
  for i in 0 ..< d.len:
    d[i] = a[i] * gain + b[i]

func o1(d, a, b, c: openArray[float32], gain: float32, i: int): float32 {.noinline.} =
  a[i] * b[i] + c[i]
func k1(
    d: var openArray[float32], a, b, c: openArray[float32], gain: float32
) {.simdLoopWith(kw1).} =
  for i in 0 ..< d.len:
    d[i] = a[i] * b[i] + c[i]

func o2(d, a, b, c: openArray[float32], gain: float32, i: int): float32 {.noinline.} =
  a[i] * b[i] - c[i]
func k2(
    d: var openArray[float32], a, b, c: openArray[float32], gain: float32
) {.simdLoopWith(kw2).} =
  for i in 0 ..< d.len:
    d[i] = a[i] * b[i] - c[i]

func o3(d, a, b, c: openArray[float32], gain: float32, i: int): float32 {.noinline.} =
  -(d[i] / b[i])
func k3(
    d: var openArray[float32], a, b, c: openArray[float32], gain: float32
) {.simdLoopWith(kw3).} =
  for i in 0 ..< d.len:
    d[i] = -(d[i] / b[i])

func o4(d, a, b, c: openArray[float32], gain: float32, i: int): float32 {.noinline.} =
  (c[i] - a[i]) / gain
func k4(
    d: var openArray[float32], a, b, c: openArray[float32], gain: float32
) {.simdLoopWith(kw4).} =
  for i in 0 ..< d.len:
    d[i] = (c[i] - a[i]) / gain

func o5(d, a, b, c: openArray[float32], gain: float32, i: int): float32 {.noinline.} =
  -(-d[i]) + a[i]
func k5(
    d: var openArray[float32], a, b, c: openArray[float32], gain: float32
) {.simdLoopWith(kw5).} =
  for i in 0 ..< d.len:
    d[i] = -(-d[i]) + a[i]

func o6(d, a, b, c: openArray[float32], gain: float32, i: int): float32 {.noinline.} =
  d[i] / b[i] + c[i]
func k6(
    d: var openArray[float32], a, b, c: openArray[float32], gain: float32
) {.simdLoopWith(kw6).} =
  for i in 0 ..< d.len:
    d[i] = d[i] / b[i] + c[i]

func o7(d, a, b, c: openArray[float32], gain: float32, i: int): float32 {.noinline.} =
  (-a[i]) * gain
func k7(
    d: var openArray[float32], a, b, c: openArray[float32], gain: float32
) {.simdLoopWith(kw7).} =
  for i in 0 ..< d.len:
    d[i] = (-a[i]) * gain

verifyExpr("a*gain+b", o0, k0, kw0)
verifyExpr("a*b+c", o1, k1, kw1)
verifyExpr("a*b-c", o2, k2, kw2)
verifyExpr("-(d/b)", o3, k3, kw3)
verifyExpr("(c-a)/gain", o4, k4, kw4)
verifyExpr("-(-d)+a", o5, k5, kw5)
verifyExpr("d/b+c", o6, k6, kw6)
verifyExpr("(-a)*gain", o7, k7, kw7)

# --- 8 expressions outside PIN native budget (literals or cost > 5) ---
when not (defined(nimNativeBackend) and defined(simdfonyLoopArray)):
  func o8(d, a, b, c: openArray[float32], gain: float32, i: int): float32 {.noinline.} =
    (a[i] + 3.25'f32) * gain - c[i]
  func k8(
      d: var openArray[float32], a, b, c: openArray[float32], gain: float32
  ) {.simdLoopWith(kw8).} =
    for i in 0 ..< d.len:
      d[i] = (a[i] + 3.25'f32) * gain - c[i]

  func o9(d, a, b, c: openArray[float32], gain: float32, i: int): float32 {.noinline.} =
    ((d[i] * a[i] - c[i]) / b[i]) + 0.5'f32
  func k9(
      d: var openArray[float32], a, b, c: openArray[float32], gain: float32
  ) {.simdLoopWith(kw9).} =
    for i in 0 ..< d.len:
      d[i] = ((d[i] * a[i] - c[i]) / b[i]) + 0.5'f32

  func o10(
      d, a, b, c: openArray[float32], gain: float32, i: int
  ): float32 {.noinline.} =
    a[i] + b[i] + c[i] + d[i] + gain
  func k10(
      d: var openArray[float32], a, b, c: openArray[float32], gain: float32
  ) {.simdLoopWith(kw10).} =
    for i in 0 ..< d.len:
      d[i] = a[i] + b[i] + c[i] + d[i] + gain

  func o11(
      d, a, b, c: openArray[float32], gain: float32, i: int
  ): float32 {.noinline.} =
    -(((a[i] - c[i]) * 2'f32 + d[i]) / gain)
  func k11(
      d: var openArray[float32], a, b, c: openArray[float32], gain: float32
  ) {.simdLoopWith(kw11).} =
    for i in 0 ..< d.len:
      d[i] = -(((a[i] - c[i]) * 2'f32 + d[i]) / gain)

  func o12(
      d, a, b, c: openArray[float32], gain: float32, i: int
  ): float32 {.noinline.} =
    3.25'f32
  func k12(
      d: var openArray[float32], a, b, c: openArray[float32], gain: float32
  ) {.simdLoopWith(kw12).} =
    for i in 0 ..< d.len:
      d[i] = 3.25'f32

  func o13(
      d, a, b, c: openArray[float32], gain: float32, i: int
  ): float32 {.noinline.} =
    ((d[i] + 1'f32) * (a[i] - 2'f32)) / b[i]
  func k13(
      d: var openArray[float32], a, b, c: openArray[float32], gain: float32
  ) {.simdLoopWith(kw13).} =
    for i in 0 ..< d.len:
      d[i] = ((d[i] + 1'f32) * (a[i] - 2'f32)) / b[i]

  func o14(
      d, a, b, c: openArray[float32], gain: float32, i: int
  ): float32 {.noinline.} =
    (c[i] / gain + a[i] / b[i]) - (d[i] * 0.25'f32)
  func k14(
      d: var openArray[float32], a, b, c: openArray[float32], gain: float32
  ) {.simdLoopWith(kw14).} =
    for i in 0 ..< d.len:
      d[i] = (c[i] / gain + a[i] / b[i]) - (d[i] * 0.25'f32)

  func o15(
      d, a, b, c: openArray[float32], gain: float32, i: int
  ): float32 {.noinline.} =
    (((a[i] + c[i]) - b[i]) * gain + d[i]) / 4'f32
  func k15(
      d: var openArray[float32], a, b, c: openArray[float32], gain: float32
  ) {.simdLoopWith(kw15).} =
    for i in 0 ..< d.len:
      d[i] = (((a[i] + c[i]) - b[i]) * gain + d[i]) / 4'f32

  verifyExpr("(a+3.25)*gain-c", o8, k8, kw8)
  verifyExpr("((d*a-c)/b)+0.5", o9, k9, kw9)
  verifyExpr("a+b+c+d+gain", o10, k10, kw10)
  verifyExpr("-(((a-c)*2+d)/gain)", o11, k11, kw11)
  verifyExpr("3.25'f32", o12, k12, kw12)
  verifyExpr("((d+1)*(a-2))/b", o13, k13, kw13)
  verifyExpr("(c/gain+a/b)-(d*0.25)", o14, k14, kw14)
  verifyExpr("(((a+c)-b)*gain+d)/4", o15, k15, kw15)

echo "t6 differential ok"
