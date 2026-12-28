## Only scalar primitives need deferred overload resolution on this Nimony.
## Keep indexing, iteration and calls to private helpers in checked generics:
## even a client with its own `[]` or `..<` must get the same lane semantics.
template wrapping(op, laneOp, signedOp: untyped) {.untyped.} =
  func laneOp[T: Lane](a, b: T): T {.inline, untyped.} =
    when T is SomeSignedInt:
      system.signedOp(a, b)
    else:
      system.op(a, b)
  func op*[N: static[int], T: Lane](a, b: Pack[N, T]): Pack[N, T] {.inline.} =
    result = default(Pack[N, T])
    for i in laneIndices(0, N):
      result.data[i] = laneOp(a.data[i], b.data[i])

wrapping(`+`, laneAdd, `+%`)
wrapping(`-`, laneSub, `-%`)
wrapping(`*`, laneMul, `*%`)

template binary(op, laneOp, constraint: untyped) {.untyped.} =
  func laneOp[T: constraint](a, b: T): T {.inline, untyped.} =
    system.op(a, b)
  func op*[N: static[int], T: constraint](a, b: Pack[N, T]): Pack[N, T] {.inline.} =
    result = default(Pack[N, T])
    for i in laneIndices(0, N):
      result.data[i] = laneOp(a.data[i], b.data[i])

binary(`/`, laneDiv, SomeFloat)
binary(`and`, laneAnd, SomeInteger)
binary(`or`, laneOr, SomeInteger)
binary(`xor`, laneXor, SomeInteger)

func laneNot[T: SomeInteger](a: T): T {.inline, untyped.} =
  system.`not`(a)
func `not`*[N: static[int], T: SomeInteger](a: Pack[N, T]): Pack[N, T] {.inline.} =
  result = default(Pack[N, T])
  for i in laneIndices(0, N):
    result.data[i] = laneNot(a.data[i])

# Resolve math overloads at definition time with concrete float operands.
template unary(op: untyped) {.untyped.} =
  func op*[N: static[int], T: SomeFloat](a: Pack[N, T]): Pack[N, T] {.inline.} =
    result = default(Pack[N, T])
    for i in laneIndices(0, N):
      when T is float32:
        result.data[i] = T(op(float32(a.data[i])))
      else:
        result.data[i] = T(op(float64(a.data[i])))

unary(`-`)
unary(abs)
unary(sqrt)
when defined(nimNativeBackend) and defined(amd64):
  include rounding
else:
  unary(floor)
  unary(ceil)
  unary(round)

func andNot*[N: static[int], T: SomeInteger](a, b: Pack[N, T]): Pack[N, T] {.inline.} =
  a and not b

# Do not call even system.!=, > or >=: these are templates that expand
# unqualified ==, < or <= at the call site. Preserve unordered NaN behavior.
func laneEq[T: Lane](a, b: T): bool {.inline, untyped.} =
  system.`==`(a, b)
func laneLt[T: Lane](a, b: T): bool {.inline, untyped.} =
  system.`<`(a, b)
func laneLe[T: Lane](a, b: T): bool {.inline, untyped.} =
  system.`<=`(a, b)
func laneNe[T: Lane](a, b: T): bool {.inline.} =
  not laneEq(a, b)
func laneGt[T: Lane](a, b: T): bool {.inline.} =
  laneLt(b, a)
func laneGe[T: Lane](a, b: T): bool {.inline.} =
  laneLe(b, a)

# Nimony does not narrow T in checked generics. Defer just the projection,
# never reinterpret an array or return a pointer.
func byteData[N: static[int], T: Lane](
    v: Pack[N, T]
): lent array[N, byte] {.inline, untyped.} =
  when T isnot byte:
    {.error: "not a byte pack".}
  v.data

func byteMask[N: static[int], T: Lane](a, b: Pack[N, T], ge: bool): uint64 {.inline.} =
  when T is uint8:
    when nativeWords:
      result = compareWords(byteData(a), byteData(b), ge)
    elif accelerateBytes:
      result = compareBytes(byteData(a), byteData(b), ge)

# All six unsigned comparisons reduce to `==` or `>=` with optional
# operand exchange and mask inversion. Invert only the active lane bits.
template comparison(name, op, left, right, ge, invert: untyped) {.untyped.} =
  func name*[N: static[int], T: Lane](a, b: Pack[N, T]): Mask[N] {.inline.} =
    when T is uint8 and ((accelerateBytes and N >= 16) or (nativeWords and N >= 8)):
      let raw = byteMask(left, right, ge)
      when invert:
        result = Mask[N](bits: lowBits(N) xor raw)
      else:
        result = Mask[N](bits: raw)
    else:
      result = default(Mask[N])
      for i in laneIndices(0, N):
        if op(a.data[i], b.data[i]):
          result.bits = result.bits or (1'u64 shl i)

comparison(eq, laneEq, a, b, false, false)
comparison(ne, laneNe, a, b, false, true)
comparison(lt, laneLt, a, b, true, true)
comparison(le, laneLe, b, a, true, false)
comparison(gt, laneGt, b, a, true, true)
comparison(ge, laneGe, a, b, true, false)
