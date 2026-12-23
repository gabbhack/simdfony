## The vector type selects the implementation, not a runtime tag. Lanes must
## stay positive and constant for a whole call. No whole-register ABI required.
type
  FirstMatchMask* = concept
    func firstTrue(m: Self): int

  CountMask* = concept
    func countTrue(m: Self): int

  AnyMask* = concept
    func any(m: Self): bool

  ByteReader = concept
    func lanes(t: typedesc[Self]): int
    func load(t: typedesc[Self]; xs: openArray[byte]; i: int): Self
    func splat(t: typedesc[Self]; k: byte): Self

  ByteEquality*[M] = concept of ByteReader
    func eq(a, b: Self): M

  ByteThreshold*[M] = concept of ByteReader
    func ge(a, b: Self): M

  Float32Arithmetic = concept
    func lanes(t: typedesc[Self]): int
    func load(t: typedesc[Self]; xs: openArray[float32]; i: int): Self
    func splat(t: typedesc[Self]; k: float32): Self
    func `+`(a, b: Self): Self
    func `*`(a, b: Self): Self

  DotVector* = concept of Float32Arithmetic
    func reduceAdd(x: Self): float32

  AxpyVector* = concept of Float32Arithmetic
    func store(xs: var openArray[float32]; i: int; x: Self)

  # Combined contracts for clients that implement multiple kernels.
  SearchMask* = concept of FirstMatchMask, CountMask, AnyMask
  ByteVector*[M] = concept of ByteEquality[M], ByteThreshold[M]
  Float32Vector* = concept of DotVector, AxpyVector
