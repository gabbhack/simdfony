## Comprehensive T6a positive tests:
## - Exact callback signature without hidden Execution param (on ALL builds incl. scalable)
## - Separate simdLoopWith companion signature (not an overload)
## - Single-input, multi-input, readsDst true/false, literals, six, horner, a*b+c, a*b-c
## - Exact aliasing, mixed aliasing, overlapping read-only inputs, adjacent spans
## - Unused slice param and `_` scalar params
## - Cross-module imports & qualified calls
import std/[assertions, syncio]
import simdfony/execution
import simdfony/loops
import deps/userloops

# Local definitions (not exported)
func localUpdate(
    dst: var openArray[float32], gain: float32, src: openArray[float32]
) {.simdLoopWith(localUpdateWith).} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i] + src[i] * gain

when not (defined(nimNativeBackend) and defined(simdfonyLoopArray)):
  func repeated(
      dst: var openArray[float32], a, b, c: openArray[float32]
  ) {.simdLoopWith(repeatedWith).} =
    for i in 0 ..< dst.len:
      dst[i] = a[i] * b[i] - c[i] + a[i] + dst[i]

proc testCallbacks() =
  # Exact original signatures MUST compile on EVERY build including -d:simdfonyScalable!
  let cbBlendOnly:
    proc(dst: var openArray[float32], a, b: openArray[float32], gain: float32) =
    userloops.blendOnly
  let cbBlend:
    proc(dst: var openArray[float32], a, b: openArray[float32], gain: float32) =
    userloops.blend
  let cbBlendWith: proc(
    exec: Execution,
    dst: var openArray[float32],
    a, b: openArray[float32],
    gain: float32,
  ) = userloops.blendWith
  let cbLinear: proc(x: var openArray[float32], gain, bias: float32) = userloops.linear
  let cbConstant: proc(dst: var openArray[float32]) = userloops.constant
  let cbDiscards: proc(dst: var openArray[float32], x, y, z: float32) =
    userloops.withDiscards

  var d = [1'f32, 2, 3, 4, 5]
  let a = [2'f32, 4, 6, 8, 10]
  let b = [1'f32, 1, 1, 1, 1]
  cbBlendOnly(d, a, b, 3'f32)
  for i in 0 ..< 5:
    assert d[i] == float32((i + 1) * 6 + 1)
  cbBlend(d, a, b, 2'f32)
  for i in 0 ..< 5:
    assert d[i] == float32((i + 1) * 4 + 1)
  cbBlendWith(max128, d, a, b, 5'f32)
  for i in 0 ..< 5:
    assert d[i] == float32((i + 1) * 10 + 1)
  # Named `exec = ...` argument matching docs/api.md (`blendWith(exec: Execution; ...)`)
  userloops.blendWith(exec = reference, d, a, b, 4'f32)
  for i in 0 ..< 5:
    assert d[i] == float32((i + 1) * 8 + 1)
  userloops.blendWith(exec = max128, d, a, b, 5'f32)
  for i in 0 ..< 5:
    assert d[i] == float32((i + 1) * 10 + 1)
  cbLinear(d, 2'f32, -1'f32)
  for i in 0 ..< 5:
    assert d[i] == float32(((i + 1) * 10 + 1) * 2 - 1)
  cbConstant(d)
  for i in 0 ..< 5:
    assert d[i] == 3.25'f32
  cbDiscards(d, 99'f32, 4'f32, -77'f32)
  for i in 0 ..< 5:
    assert d[i] == 13'f32

proc testSingleInput() =
  var x = default(array[261, float32])
  for exec in [autoSelect, reference, max128, max256, max512]:
    for n in 0 .. 259:
      if n > 66 and n notin 127 .. 129 and n < 255:
        continue
      for i in 0 ..< x.len:
        x[i] = float32(i)
      if exec == autoSelect:
        linear(x.toOpenArray(1, n), 3'f32, 1'f32)
        nested(x.toOpenArray(1, n), 2'f32, 3'f32)
      else:
        linearWith(exec, x.toOpenArray(1, n), 3'f32, 1'f32)
        nestedWith(exec, x.toOpenArray(1, n), 2'f32, 3'f32)
      for i in 0 ..< x.len:
        let v = float32(i * 3 + 1)
        let expected =
          if i > 0 and i <= n:
            -(v * v - 2'f32) / 4'f32
          else:
            float32(i)
        assert x[i] == expected
      if exec == autoSelect:
        constant(x.toOpenArray(1, n))
      else:
        constantWith(exec, x.toOpenArray(1, n))
      for i in 0 ..< x.len:
        let expected =
          if i > 0 and i <= n:
            3.25'f32
          else:
            float32(i)
        assert x[i] == expected
      if exec == autoSelect:
        offset(x.toOpenArray(1, n), 2'f32)
      else:
        offsetWith(exec, x.toOpenArray(1, n), 2'f32)
      for i in 0 ..< x.len:
        let expected =
          if i > 0 and i <= n:
            9.75'f32
          else:
            float32(i)
        assert x[i] == expected

  var longForm = default(array[65, float32])
  for exec in [autoSelect, reference, max128, max256, max512]:
    for i in 0 ..< longForm.len:
      longForm[i] = 0'f32
    sixWith(exec, longForm, 1'f32, 2'f32, 3'f32, 4'f32, 5'f32, 6'f32)
    for v in longForm:
      assert v == 21'f32
    hornerWith(exec, longForm, 1'f32, 2'f32, 3'f32, 4'f32, 5'f32)
    for v in longForm:
      assert v == 214415'f32

proc testMultiAndAliasing() =
  var x, y, z, dst = default(array[131, float32])
  for i in 0 ..< x.len:
    x[i] = float32(i)
    y[i] = float32(3 * i + 1)
    z[i] = float32(i + 1)
  for n in 0 .. x.len:
    if n > 66 and n notin 127 .. 131:
      continue
    # Distinct sentinels detect stray copies without a literal broadcast (§3.1).
    for i in 0 ..< dst.len:
      dst[i] = float32(-7 - i)
    blend(
      dst.toOpenArray(0, n - 1), x.toOpenArray(0, n - 1), y.toOpenArray(0, n - 1), 2'f32
    )
    for i in 0 ..< n:
      assert dst[i] == float32(5 * i + 1)
    for i in n ..< dst.len:
      assert dst[i] == float32(-7 - i)

    # Exact aliasing dst == a
    blend(
      dst.toOpenArray(0, n - 1),
      dst.toOpenArray(0, n - 1),
      y.toOpenArray(0, n - 1),
      2'f32,
    )
    for i in 0 ..< n:
      assert dst[i] == float32(13 * i + 3)

    # Overlapping read-only inputs disjoint from dst
    if n < x.len:
      blend(
        dst.toOpenArray(0, n - 1), x.toOpenArray(0, n - 1), x.toOpenArray(1, n), 2'f32
      )
      for i in 0 ..< n:
        assert dst[i] == float32(3 * i + 1)
    for i in n ..< dst.len:
      assert dst[i] == float32(-7 - i)

    # Unused input slice with valid identical/disjoint span
    withUnused(dst.toOpenArray(0, n - 1), y.toOpenArray(0, n - 1), 5'f32)
    withUnused(dst.toOpenArray(0, n - 1), dst.toOpenArray(0, n - 1), -5'f32)

  # Adjacent spans + mixed exact aliasing across all Execution policies
  for exec in [autoSelect, reference, max128, max256, max512]:
    var data = default(array[130, float32])
    for i in 0 ..< data.len:
      data[i] = float32(i)
    blendWith(
      exec,
      data.toOpenArray(0, 64),
      data.toOpenArray(65, 129),
      data.toOpenArray(0, 64),
      2'f32,
    )
    for i in 0 ..< 65:
      assert data[i] == float32(3 * i + 130)
    blendWith(
      exec,
      data.toOpenArray(0, 63),
      data.toOpenArray(65, 128),
      data.toOpenArray(66, 129),
      2'f32,
    )
    for i in 0 ..< 64:
      assert data[i] == float32(3 * i + 196)
    localUpdateWith(exec, data, 2'f32, data)
    for i in 0 ..< 64:
      assert data[i] == float32(3 * (3 * i + 196))

proc testThreeInputs() =
  var x, y, z, dst = default(array[66, float32])
  for exec in [autoSelect, reference, max128, max256, max512]:
    for n in 0 .. 65:
      for i in 0 .. 65:
        x[i] = float32(i)
        y[i] = 3'f32
        z[i] = float32(i + 1)
        dst[i] = -7'f32
      let a = x.toOpenArray(0, n - 1)
      let b = y.toOpenArray(0, n - 1)
      let c = z.toOpenArray(0, n - 1)
      var d = dst.toOpenArray(0, n - 1)

      # a*b + c
      triplePlusWith(exec, d, a, b, c)
      for i in 0 ..< n:
        assert d[i] == float32(4 * i + 1)
      assert dst[n] == -7'f32

      # a*b - c
      tripleMinusWith(exec, d, a, b, c)
      for i in 0 ..< n:
        assert d[i] == float32(2 * i - 1)
      assert dst[n] == -7'f32

      when not (defined(nimNativeBackend) and defined(simdfonyLoopArray)):
        repeatedWith(exec, d, a, b, c)
        for i in 0 ..< n:
          assert d[i] == float32(5 * i - 2)
        repeatedWith(exec, d, d, d, d)
        for i in 0 ..< n:
          assert d[i] == float32((5 * i - 2) * (5 * i - 1))

      for i in 0 ..< n:
        d[i] = float32(i)
      triplePlusWith(exec, d, d, d, d)
      for i in 0 ..< n:
        assert d[i] == float32(i * i + i)
      for i in 0 ..< n:
        d[i] = float32(i)
      tripleMinusWith(exec, d, d, d, d)
      for i in 0 ..< n:
        assert d[i] == float32(i * i - i)
      assert dst[n] == -7'f32

testCallbacks()
testSingleInput()
testMultiAndAliasing()
testThreeInputs()
echo "t6 positive ok"
