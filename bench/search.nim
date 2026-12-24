## Linux amd64 and native arm64. Cycle through absent and late-match needles.
import simdfony, simdfony/dispatch, std/[syncio, assertions, volatile]
when defined(nimNativeBackend):
  import std/monotimes
  proc now(): float64 = float64(ticks(getMonoTime())) * 1.0e-9
else:
  proc now(): float64 {.importc: "sf_now", header: "${path}/reference.h".}
  when defined(amd64):
    func sse2(p: ptr byte; n: int; k: byte): int {.importc: "sf_sse2", header: "${path}/reference.h".}
func simple(data: openArray[byte]; key: byte): int {.noinline.} =
  for i in 0 ..< data.len:
    if data[i] == key: return i
  return -1

# Hold the vector width and needle sequence fixed. Compare loop styles
# separately from the choice of a scalar or zero-padded tail.
func manualScalar(xs: openArray[byte]; key: byte): int {.noinline.} =
  let needle = U8s.splat(key)
  var i = 0
  while i <= xs.len - U8s.lanes:
    let j = U8s.load(xs, i).eq(needle).firstTrue
    if j >= 0: return i + j
    inc i, U8s.lanes
  while i < xs.len:
    if xs[i] == key: return i
    inc i
  -1

func iterScalar(xs: openArray[byte]; key: byte): int {.noinline.} =
  let needle = U8s.splat(key)
  for i, v in xs.fullPacks(U8s):
    let j = v.eq(needle).firstTrue
    if j >= 0: return i + j
  var k = xs.len - xs.len mod U8s.lanes
  while k < xs.len:
    if xs[k] == key: return k
    inc k
  -1

func manualMask(xs: openArray[byte]; key: byte): int {.noinline.} =
  let needle = U8s.splat(key)
  var i = 0
  while i <= xs.len - U8s.lanes:
    let j = U8s.load(xs, i).eq(needle).firstTrue
    if j >= 0: return i + j
    inc i, U8s.lanes
  if i < xs.len:
    let (tail, n) = U8s.loadPart(xs, i)
    let j = (tail.eq(needle) and U8s.firstN(n)).firstTrue
    if j >= 0: return i + j
  -1

func iterMask(xs: openArray[byte]; key: byte): int {.noinline.} =
  let needle = U8s.splat(key)
  for offset, v, active in xs.packs(U8s):
    let j = (v.eq(needle) and active).firstTrue
    if j >= 0: return offset + j
  -1

func iterActive(xs: openArray[byte]; key: byte): int {.noinline.} =
  let needle = U8s.splat(key)
  var offset = 0
  for part in xs.activePacks(U8s):
    let j = part.eq(needle).firstTrue
    if j >= 0: return offset + j
    inc offset, U8s.lanes
  -1

template measure(name, data, rounds, needle, operation: untyped) {.untyped.} =
  block:
    var best = 1.0e9
    for trial in 0 .. 3:
      var checksum = 0
      let start = now()
      for j in 0 ..< rounds:
        let needle = byte(252 + (j and 3))
        checksum = checksum + operation
      let elapsed = now() - start
      if checksum != (data.len-4) * (rounds div 4):
        failedAssertImpl("search benchmark checksum mismatch")
      if trial > 0 and elapsed < best: best = elapsed
    echo name, " (ns/scan): ", best * 1.0e9 / float64(rounds)

proc run(length, rounds: int) =
  # Keep the same runtime length for all contenders. Otherwise GCC clones
  # and unrolls the noinline SSE2 reference for each constant buffer size.
  var requested = length
  let n = volatileLoad(addr requested)
  var x = newSeq[byte](n)
  for i in 0 ..< n: x[i] = byte(i mod 251)
  x[n-1] = 255'u8
  let host = detectSimd()
  echo "length: ", n, " target: ", host
  measure("Nimony loop", x, rounds, k, simple(x, k))
  when defined(amd64) and not defined(nimNativeBackend):
    measure("manual SSE2", x, rounds, k, sse2(addr x[0], n, k))
  measure("static default", x, rounds, k, findByte(x, k))
  measure("dispatched", x, rounds, k, findByte(host, x, k))
  echo "fixed lanes: ", U8s.lanes
  measure("while + scalar tail", x, rounds, k, manualScalar(x, k))
  measure("fullPacks + scalar tail", x, rounds, k, iterScalar(x, k))
  measure("while + masked tail", x, rounds, k, manualMask(x, k))
  measure("packs + masked tail", x, rounds, k, iterMask(x, k))
  measure("activePacks", x, rounds, k, iterActive(x, k))

run(65, 200000)
run(4099, 10000)
run(1048579, 80)
