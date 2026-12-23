## Expand once at module scope. Clients call real, constrained overloads;
## their operands are never substituted into a loop or evaluated twice.
template wrapping(op, signedOp: untyped) {.untyped.} =
  func op*[N: static[int]; T: Lane](a, b: Pack[N, T]): Pack[N, T] {.inline, untyped.} =
    result = default(Pack[N, T])
    for i in 0 ..< N:
      when T is SomeSignedInt: result.data[i] = signedOp(a.data[i], b.data[i])
      else: result.data[i] = op(a.data[i], b.data[i])

wrapping(`+`, `+%`)
wrapping(`-`, `-%`)
wrapping(`*`, `*%`)

template binary(op, constraint: untyped) {.untyped.} =
  func op*[N: static[int]; T: constraint](a, b: Pack[N, T]): Pack[N, T] {.inline, untyped.} =
    result = default(Pack[N, T])
    for i in 0 ..< N: result.data[i] = op(a.data[i], b.data[i])

binary(`/`, SomeFloat)
binary(`and`, SomeInteger)
binary(`or`, SomeInteger)
binary(`xor`, SomeInteger)

template unary(op, constraint: untyped) {.untyped.} =
  func op*[N: static[int]; T: constraint](a: Pack[N, T]): Pack[N, T] {.inline, untyped.} =
    result = default(Pack[N, T])
    for i in 0 ..< N: result.data[i] = op(a.data[i])

unary(`not`, SomeInteger)
unary(abs, SomeFloat)
unary(sqrt, SomeFloat)
unary(floor, SomeFloat)
unary(ceil, SomeFloat)
unary(round, SomeFloat)

func andNot*[N: static[int]; T: SomeInteger](a, b: Pack[N, T]): Pack[N, T] {.inline.} =
  a and not b

template comparison(name, op: untyped) {.untyped.} =
  func name*[N: static[int]; T: Lane](a, b: Pack[N, T]): Mask[N] {.inline, untyped.} =
    result = default(Mask[N])
    for i in 0 ..< N:
      if op(a.data[i], b.data[i]): result.bits = result.bits or (1'u64 shl i)

comparison(eq, `==`)
comparison(ne, `!=`)
comparison(lt, `<`)
comparison(le, `<=`)
comparison(gt, `>`)
comparison(ge, `>=`)
