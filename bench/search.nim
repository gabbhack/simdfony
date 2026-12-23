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

template measure(name, data, rounds, needle, operation: untyped) {.untyped.} =
  block:
    var best = 1.0e9
    for trial in 0 .. 3:
      var checksum = 0
      let start = now()
      for j in 0 ..< rounds:
        let needle = byte(252 + (j and 3))
        checksum += operation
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
run(65, 200000)
run(4099, 10000)
run(1048579, 80)
