## An immediate, never a callback or a runtime comparison selector.
import policy, trusted/capabilities

type ByteTest* = enum
  testEq, testLt, testLe, testNe, testGe, testGt

template requireBytes*(span, lane, count: typedesc) {.untyped.} =
  when not (span is system.openArray[system.byte] and lane is system.byte and count is system.int):
    {.error: "simdFilter: expected built-in openArray[byte], byte and int".}

func accepts[op: static[ByteTest]](v, k: byte): bool {.inline.} =
  when op == testEq: v == k
  elif op == testNe: v != k
  elif op == testLt: v < k
  elif op == testLe: v <= k
  elif op == testGt: v > k
  else: v >= k

func finishFilter*[op: static[ByteTest]](xs: var openArray[byte]; key: byte;
    start, written: int): int {.inline,
    requires: 0 <= written and written <= start and start <= xs.len.} =
  result = written
  var i = start
  while system.`<`(i, xs.len):
    {.invariant: 0 <= result and result <= i and i <= xs.len.}
    let v = xs[i]
    if accepts[op](v, key):
      xs[result] = v
      inc result
    inc i

const hasFilterTarget* = x86Kernels

func useFilterTarget(xs: openArray[byte]): bool {.inline.} =
  xs.len >= filterBlock and filterPlan(usableFeatures(), xs.len) == packed64

template selectFilter*(xs, key, op, wide: untyped): untyped {.untyped.} =
  when hasFilterTarget:
    if useFilterTarget(xs): return wide
  return finishFilter[op](xs, key, 0, 0)
