## Regression test for style-insensitive parameter collisions under ignoreStyle.
## Ensures generated internal locals (`simdfonyOff`, `simdfonyPack`, `simdfonyVal`,
## `simdfonyTailVal`, `simdfonyIdx`, `simdfonyActive`, `simdfonyIgnored`) never
## shadow user parameters like `simdfony_Off` under `{.feature: "ignoreStyle".}`.
{.feature: "ignoreStyle".}
import simdfony/loops, simdfony/execution, std/[assertions, syncio]

func scaleOff*(dst: var openArray[float32]; simdfony_Off: float32) {.simdLoopWith(scaleOffWith).} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i] * simdfony_Off

func scaleOffLit*(dst: var openArray[float32]; simdfony_Off: float32) {.simdLoopWith(scaleOffLitWith).} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i] * simdfony_Off + 0.0'f32

func manyInternalNames*(dst: var openArray[float32];
                        simdfony_Off, simdfony_End, simdfony_Len,
                        simdfony_Step, simdfony_Base, simdfony_Pack,
                        simdfony_Val, simdfony_Idx, simdfony_Active,
                        simdfony_Tail_Val, simdfony_Ignored: float32) {.simdLoopWith(manyInternalNamesWith).} =
  for i in 0 ..< dst.len:
    dst[i] = dst[i] + simdfony_Off + simdfony_End + simdfony_Len +
             simdfony_Step + simdfony_Base + simdfony_Pack +
             simdfony_Val + simdfony_Idx + simdfony_Active +
             simdfony_Tail_Val + simdfony_Ignored

var a = [2.0'f32, 2.0, 2.0, 2.0, 2.0]
scaleOff(a, 2.0'f32)
for v in a: assert v == 4.0'f32

for exec in [autoSelect, reference, max128, max256, max512]:
  var b = [2.0'f32, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0]
  scaleOffWith(exec = exec, b, 2.0'f32)
  for v in b: assert v == 4.0'f32
  scaleOffLitWith(exec = exec, b, 2.0'f32)
  for v in b: assert v == 8.0'f32
  manyInternalNamesWith(exec = exec, b,
    1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32)
  for v in b: assert v == 19.0'f32

echo "t6 ignoreStyle ok"
