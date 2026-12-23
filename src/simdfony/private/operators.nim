## Expand once at module scope. Clients call real, constrained overloads;
## their operands are never substituted into a loop or evaluated twice.
template wrapping(op, signedOp: untyped) {.untyped.} =
  func op*[N: static[int]; T: Lane](a, b: Pack[N, T]): Pack[N, T] {.inline, untyped.} =
    result = default(Pack[N, T])
    for i in 0 ..< N:
      when T is SomeSignedInt: result.data[i] = system.signedOp(a.data[i], b.data[i])
      else: result.data[i] = system.op(a.data[i], b.data[i])

wrapping(`+`, `+%`)
wrapping(`-`, `-%`)
wrapping(`*`, `*%`)

template binary(op, constraint: untyped) {.untyped.} =
  func op*[N: static[int]; T: constraint](a, b: Pack[N, T]): Pack[N, T] {.inline, untyped.} =
    result = default(Pack[N, T])
    for i in 0 ..< N: result.data[i] = system.op(a.data[i], b.data[i])

binary(`/`, SomeFloat)
binary(`and`, SomeInteger)
binary(`or`, SomeInteger)
binary(`xor`, SomeInteger)

template unary(op, constraint: untyped) {.untyped.} =
  func op*[N: static[int]; T: constraint](a: Pack[N, T]): Pack[N, T] {.inline, untyped.} =
    result = default(Pack[N, T])
    for i in 0 ..< N: result.data[i] = op(a.data[i])

unary(`not`, SomeInteger)

# Like the binary operators, bind negation even when the caller provides
# a float32 overload. The generic body is instantiated in the caller.
func `-`*[N: static[int]; T: SomeFloat](a: Pack[N, T]): Pack[N, T] {.inline, untyped.} =
  result = default(Pack[N, T])
  for i in 0 ..< N: result.data[i] = system.`-`(a.data[i])

unary(abs, SomeFloat)
unary(sqrt, SomeFloat)
when defined(nimNativeBackend) and defined(amd64):
  include rounding
else:
  unary(floor, SomeFloat)
  unary(ceil, SomeFloat)
  unary(round, SomeFloat)

func andNot*[N: static[int]; T: SomeInteger](a, b: Pack[N, T]): Pack[N, T] {.inline.} =
  a and not b

# All six unsigned comparisons reduce to `==` or `>=` with optional
# operand exchange and mask inversion. Invert only the active lane bits.
template comparison(name, op, left, right, mode, invert: untyped) {.untyped.} =
  func name*[N: static[int]; T: Lane](a, b: Pack[N, T]): Mask[N] {.inline, untyped.} =
    when T is uint8 and N <= 64 and ((accelerateBytes and N >= 16) or (nativeWords and N >= 8)):
      var raw = 0'u64
      when arkhamSse2 and N >= 16:
        raw = compareRegisters(left.data, right.data, mode == 1)
      elif nativeWords:
        raw = compareWords(left.data, right.data, mode == 1)
      else:
        raw = compareBytes(addr left.data[0], addr right.data[0], N, mode)
      when invert: result = Mask[N](bits: lowBits(N) xor raw)
      else: result = Mask[N](bits: raw)
    else:
      result = default(Mask[N])
      for i in 0 ..< N:
        if op(a.data[i], b.data[i]): result.bits = result.bits or (1'u64 shl i)

comparison(eq, `==`, a, b, 0, false)
comparison(ne, `!=`, a, b, 0, true)
comparison(lt, `<`, a, b, 1, true)
comparison(le, `<=`, b, a, 1, false)
comparison(gt, `>`, b, a, 1, true)
comparison(ge, `>=`, a, b, 1, false)
