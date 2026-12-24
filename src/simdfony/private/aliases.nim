## The public spelling is deliberate; avoid compiler-specific identifier pasting.
template shapes(T, base, small, medium, large, preferred: untyped) {.untyped.} =
  type
    small* = Pack[base, T]
    medium* = Pack[base * 2, T]
    large* = Pack[base * 4, T]
  when defined(simdfonyV4):
    type preferred* = large
  elif defined(simdfonyV3):
    type preferred* = medium
  else:
    type preferred* = small

shapes(uint8,   16, U8x16, U8x32, U8x64, U8s)
shapes(uint16,   8, U16x8, U16x16, U16x32, U16s)
shapes(uint32,   4, U32x4, U32x8, U32x16, U32s)
shapes(uint64,   2, U64x2, U64x4, U64x8, U64s)
shapes(int8,    16, I8x16, I8x32, I8x64, I8s)
shapes(int16,    8, I16x8, I16x16, I16x32, I16s)
shapes(int32,    4, I32x4, I32x8, I32x16, I32s)
shapes(int64,    2, I64x2, I64x4, I64x8, I64s)
shapes(float32,  4, F32x4, F32x8, F32x16, F32s)
shapes(float64,  2, F64x2, F64x4, F64x8, F64s)
