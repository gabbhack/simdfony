## Hostile shadowing and forbidden bindings test for simdLoop / simdLoopWith.
## Deliberately shadows built-in operators and names in the caller's module;
## uses independent integer oracles so broken bindings cannot mask failures.
import simdfony/loops, simdfony/execution, std/[assertions, syncio]

func `==`(x, y: int32): bool =
  false
func `<`(a, b: int): bool =
  false
func `<=`(a, b: int): bool =
  false
func `-`(a, b: int): int =
  -1
func `+`(a, b: int): int =
  -1
func len(x: openArray[float32]): int =
  2
func `-`(x: float32): float32 =
  23'f32
func `+`(x, y: float32): float32 =
  23'f32
func `-`(x, y: float32): float32 =
  23'f32
func `*`(x, y: float32): float32 =
  23'f32
func `/`(x, y: float32): float32 =
  23'f32
func `[]`(x: array[4, float32], i: int): float32 =
  12'f32
func `[]`(x: var openArray[float32], i: int): var float32 =
  system.`[]`(x, 0)
iterator `..<`(a, b: int): int =
  yield a

# A module-level `when` introduces no local scope. Comments around the
# declaration are allowed and the second discard must leave the companion free.
when true:
  simdLoopWith(simdfonyIgnoredX):
    ## Double each element.
    func twice(dst: var openArray[float32], _, _: float32) =
      for simdfonyIgnoredXX in 0 ..< dst.len:
        dst[simdfonyIgnoredXX] = dst[simdfonyIgnoredXX] + dst[simdfonyIgnoredXX]
    ## End of the documented routine.

# Short expression (fits PIN native array budget)
func shortOp(x: var openArray[float32], k: float32) {.simdLoopWith(shortOpWith).} =
  for i in 0 ..< x.len:
    x[i] = -x[i] + k

# Literal expression (exercises fixed-width pack + tail even on PIN native)
when not (defined(nimNativeBackend) and defined(simdfonyLoopArray)):
  func longOp(x: var openArray[float32], k: float32) {.simdLoopWith(longOpWith).} =
    for i in 0 ..< x.len:
      x[i] = (x[i] * 2'f32 - k) / 2'f32

  # Tricky parameter names colliding with internal names + doc comments
  func increment(
      xs: var openArray[float32],
      system, simdfonyPack, simdfonyOff, simdfonyIdx: float32,
  ) {.simdLoopWith(incrementWith).} =
    ## Doc comment before loop.
    for i in 0 ..< xs.len:
      ## Doc comment inside loop.
      xs[i] = (xs[i] + system + simdfonyPack - simdfonyOff - simdfonyIdx) * 1'f32

# Multi-input with hostile operators
func blendHostile(
    dst: var openArray[float32], a, b: openArray[float32], k: float32
) {.simdLoopWith(blendHostileWith).} =
  for i in 0 ..< dst.len:
    dst[i] = a[i] * k + b[i]

proc checkAll() =
  var d = [1'f32, 3'f32]
  twice(d, 1'f32, 2'f32)
  simdfonyIgnoredX(max128, d, 3'f32, 4'f32)
  assert d[0] == 4'f32 and d[1] == 12'f32

  for exec in [autoSelect, reference, max128, max256, max512]:
    var x = default(array[69, float32])
    var i = 0
    while system.`<`(i, 69):
      x[i] = float32(i)
      i = system.`+`(i, 1)

    if exec == autoSelect:
      shortOp(x, 100'f32)
    else:
      shortOpWith(exec, x, 100'f32)

    when not (defined(nimNativeBackend) and defined(simdfonyLoopArray)):
      if exec == autoSelect:
        longOp(x, 10'f32)
      else:
        longOpWith(exec, x, 10'f32)
      i = 0
      while system.`<`(i, 69):
        assert x[i] == float32(system.`-`(95, i))
        i = system.`+`(i, 1)

      i = 0
      while system.`<`(i, 69):
        x[i] = float32(i)
        i = system.`+`(i, 1)
      if exec == autoSelect:
        increment(x, 3'f32, 2'f32, 1'f32, 3'f32)
      else:
        incrementWith(exec, x, 3'f32, 2'f32, 1'f32, 3'f32)
      i = 0
      while system.`<`(i, 69):
        assert x[i] == float32(system.`+`(i, 1))
        i = system.`+`(i, 1)
    else:
      i = 0
      while system.`<`(i, 69):
        assert x[i] == float32(system.`-`(100, i))
        i = system.`+`(i, 1)

    var a, b, dst = default(array[69, float32])
    i = 0
    while system.`<`(i, 69):
      a[i] = float32(i)
      b[i] = float32(system.`+`(i, 1))
      i = system.`+`(i, 1)
    if exec == autoSelect:
      blendHostile(dst, a, b, 2'f32)
    else:
      blendHostileWith(exec, dst, a, b, 2'f32)
    i = 0
    while system.`<`(i, 69):
      assert dst[i] == float32(system.`+`(system.`*`(i, 3), 1))
      i = system.`+`(i, 1)

checkAll()
echo "t6 bindings ok"
