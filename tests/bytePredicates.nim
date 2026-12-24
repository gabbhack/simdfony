## The reference inspects original values in order, never the dead suffix.
import simdfony/experimental, std/[assertions, syncio]

func equalTo(xs: var openArray[byte]; k: byte): int {.simdFilter.} =
  for x in xs: keep x == k
func exclude*(xs: var openArray[byte]; k: byte): int {.simdFilter.} =
  for x in xs: keep x != k
func below(xs: var openArray[byte]; k: byte): int {.simdFilter.} =
  for x in xs: keep x < k
func atMost(xs: var openArray[byte]; k: byte): int {.simdFilter.} =
  for x in xs: keep x <= k
func above(xs: var openArray[byte]; k: byte): int {.simdFilter.} =
  for x in xs: keep x > k
func atLeast(xs: var openArray[uint8]; k: uint8): int {.simdFilter.} =
  for x in xs: keep x >= k
simdFilter:
  proc nonzero(xs: var openArray[byte]): int =
    for x in xs: keep(x != 0'u8)

when defined(simdfonyPredicateModel):
  {.compile: "contracts/filterCalls.c".}
  var vbmi2 {.importc: "sf_test_vbmi2".}: cint
  proc beginCalls() {.importc: "sf_begin_predicate", header: "${path}/contracts/predicateModel.h".}
  proc queries(): cint {.importc: "sf_predicate_queries", header: "${path}/contracts/predicateModel.h".}
  proc blocks(): cint {.importc: "sf_predicate_blocks", header: "${path}/contracts/predicateModel.h".}
  proc enabled(): cint {.importc: "sf_predicate_enabled", header: "${path}/contracts/predicateModel.h".}

func expected(op, value, key: int): bool {.noinline.} =
  case op
  of 0: value == key
  of 1: value != key
  of 2: value < key
  of 3: value <= key
  of 4: value > key
  of 5: value >= key
  else: value != 0

proc check(input: openArray[byte]; offset: int; key: byte) =
  var storage = default(array[642, byte])
  for op in 0 .. 6:
    storage[offset-1] = 17
    storage[offset+input.len] = 99
    var dst = storage.toOpenArray(offset, offset+input.len-1)
    for i in 0 ..< input.len: dst[i] = input[i]
    when defined(simdfonyPredicateModel):
      beginCalls()
    let n = case op
      of 0: equalTo(dst, key)
      of 1: exclude(dst, key)
      of 2: below(dst, key)
      of 3: atMost(dst, key)
      of 4: above(dst, key)
      of 5: atLeast(dst, key)
      else: nonzero(dst)
    when defined(simdfonyPredicateModel):
      assert int(queries()) == int(input.len >= 64), "wrong predicate feature count"
      assert int(blocks()) == int(enabled())*(input.len div 64), "wrong predicate block count"
    assert storage[offset-1] == 17 and storage[offset+input.len] == 99
    var j = 0
    for value in input:
      if expected(op, int(value), int(key)):
        assert j < n and dst[j] == value, "wrong predicate prefix"
        inc j
    assert n == j, "wrong predicate length"

var values = default(array[512, byte])
# All 65,536 ordered pairs, both on complete blocks and in the scalar
# remainder. The odd stride permutes the byte domain without repeats.
for i in 0 ..< values.len: values[i] = byte((i*73+131) mod 256)
when defined(simdfonyPredicateModel):
  check(values, 1, 200'u8) # BW alone cannot authorize VBMI2.
  vbmi2 = 1
for k in 0 .. 255:
  check(values, k mod 64+1, byte(k))
  for j in 0 .. 7: check(values.toOpenArray(j*32,j*32+31), 1, byte(k))
# Every tail length and alignment; include all-kept, all-dropped, then mixed.
for i in 0 ..< 64:
  values[i] = 0
  values[64+i] = 255
for n in 0 .. 257:
  for k in [0'u8, 1'u8, 127'u8, 128'u8, 254'u8, 255'u8]:
    check(values.toOpenArray(0,n-1), 1+n mod 64, k)
echo "byte predicates ok"
