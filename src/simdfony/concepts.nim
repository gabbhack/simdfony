## The vector type selects the implementation, not a runtime tag. Lanes must
## stay positive and constant for a whole call. No whole-register ABI required.
type
  SearchMask* = concept
    func firstTrue(m: Self): int
    func countTrue(m: Self): int
    func any(m: Self): bool

  ByteVector*[M] = concept
    func lanes(t: typedesc[Self]): int
    func load(t: typedesc[Self]; xs: openArray[byte]; i: int): Self
    func splat(t: typedesc[Self]; k: byte): Self
    func eq(a, b: Self): M
    func ge(a, b: Self): M

  Float32Vector* = concept
    func lanes(t: typedesc[Self]): int
    func load(t: typedesc[Self]; xs: openArray[float32]; i: int): Self
    func store(xs: var openArray[float32]; i: int; x: Self)
    func splat(t: typedesc[Self]; k: float32): Self
    func `+`(a, b: Self): Self
    func `*`(a, b: Self): Self
    func reduceAdd(x: Self): float32
