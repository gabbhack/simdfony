## Fixed concrete pack aliases only.
## Variable-width aliases (U8s, F32s, etc.) and -d:simdfonyV3/V4 are removed in V2.
template concreteShapes(T, base, small, medium, large: untyped) {.untyped.} =
  type
    small* = Pack[base, T]
    medium* = Pack[base * 2, T]
    large* = Pack[base * 4, T]

concreteShapes(uint8,   16, U8x16, U8x32, U8x64)
concreteShapes(uint16,   8, U16x8, U16x16, U16x32)
concreteShapes(uint32,   4, U32x4, U32x8, U32x16)
concreteShapes(uint64,   2, U64x2, U64x4, U64x8)
concreteShapes(int8,    16, I8x16, I8x32, I8x64)
concreteShapes(int16,    8, I16x8, I16x16, I16x32)
concreteShapes(int32,    4, I32x4, I32x8, I32x16)
concreteShapes(int64,    2, I64x2, I64x4, I64x8)
concreteShapes(float32,  4, F32x4, F32x8, F32x16)
concreteShapes(float64,  2, F64x2, F64x4, F64x8)
