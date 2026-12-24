import simdfony, simdfony/experimental, simdfony/dispatch, simdfony/multiversion, std/[assertions, options, syncio]
{.compile: "allocations.c".}
{.passL: "-Wl,--wrap=mi_malloc,--wrap=mi_calloc,--wrap=mi_realloc,--wrap=malloc,--wrap=calloc,--wrap=realloc".}
proc allocations(): csize_t {.importc: "sf_allocations".}

template assertNoAlloc(body: untyped) {.untyped.} =
  block:
    let before = allocations()
    body
    if allocations() != before: failedAssertImpl("unexpected kernel allocation")

func blend(dst: var openArray[float32]; a, b: openArray[float32]; gain: float32) {.simdLoop.} =
  for i in 0 ..< dst.len: dst[i] = a[i] * gain + b[i]

func rejectKey(data: var openArray[byte]; key: byte): int {.simdFilter.} =
  for x in data: keep x != key

proc check(data: var openArray[byte]; x, y: var openArray[float32]) {.noinline.} =
  let plan = prepareGather([3, 0, 0, 2]).get
  assertNoAlloc:
    assert data.findByte(2'u8) == -1 and countByte(avx512, data, 0'u8) == data.len
    assert data.isAscii and data.tryGather(plan).isSome
    assert data.removeByte(1'u8) == data.len
    assert rejectKey(data, 1'u8) == data.len
    let n = simdCountIf(U8s, data, v): v.eq(U8s.zero)
    assert n == data.len
  assertNoAlloc:
    simdMap(F32s, x, v): v + F32s.splat(1'f32)
    axpy(y, x, 2'f32)
    assert dot(x, y) == float32(2 * x.len)
    assert dotWide(x, y) == float64(2 * x.len)
    blend(y, x, y, 3'f32)
    assert dot(x, y) == float32(5 * x.len)

var data = default(array[257, byte])
var x, y: array[65, float32]
# Prove the hook sees actual Nimony allocations, not just a synthetic C call.
let start = allocations()
let control = newSeq[byte](data.len)
if allocations() == start: failedAssertImpl("allocation control not observed")
assert control[1] == 0
check(data, x, y)
echo "allocation controls ok"
