## Regression tests for `{.feature: "ignoreStyle".}` in simdLoop / simdLoopWith:
## 1. Style-insensitive parameter, span, type (`open_array[float_32]`, `float_32`),
##    and loop-index resolution (`gainVal` <-> `gain_val`, `dstArr` <-> `dst_arr`).
## 2. Immune to colliding globals (`simdfony_style_probe`, `probe_field`).
## 3. Generated internal locals (`simdfonyOff`, `simdfonyPack`, `simdfonyVal`, etc.)
##    never shadow user parameters like `simdfony_Off` under ignoreStyle.
{.feature: "ignoreStyle".}
import simdfony/loops, simdfony/execution, std/[assertions, syncio]

const simdfony_style_probe* = 1
const probe_field* = 1

func fillStyle*(dstArr: var open_array[float_32]; gainVal: float_32) {.simdLoopWith(fillStyleWith).} =
  for i in 0 ..< dst_arr.len:
    dst_arr[i] = gain_val

func blendStyle*(dstArr: var open_array[float_32]; srcArr: open_array[float_32];
                 gainVal: float_32) {.simdLoopWith(blendStyleWith).} =
  for idxVal in 0 ..< dst_arr.len:
    dst_arr[idx_val] = src_arr[idx_val] * gain_val + dst_arr[idx_val]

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

fillStyle(a, 3.5'f32)
for v in a: assert v == 3.5'f32

let src = [1.0'f32, 2.0, 3.0, 4.0, 5.0]
blendStyle(a, src, 2.0'f32)
for i in 0 ..< 5: assert a[i] == float32(i + 1) * 2.0'f32 + 3.5'f32

for exec in [autoSelect, reference, max128, max256, max512]:
  var b = [2.0'f32, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0]
  fillStyleWith(exec = exec, b, 2.0'f32)
  for v in b: assert v == 2.0'f32
  scaleOffWith(exec = exec, b, 2.0'f32)
  for v in b: assert v == 4.0'f32
  scaleOffLitWith(exec = exec, b, 2.0'f32)
  for v in b: assert v == 8.0'f32
  manyInternalNamesWith(exec = exec, b,
    1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32, 1'f32)
  for v in b: assert v == 19.0'f32

echo "t6 ignoreStyle ok"
