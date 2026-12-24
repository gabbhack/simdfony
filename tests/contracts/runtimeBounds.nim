import simdfony, std/[syncio, cmdline]

proc check(data: var openArray[byte]; i: int; write: bool) {.noinline.} =
  if write:
    data.store(i, U8x16.zero)
  else:
    echo U8x16.load(data, i)[0]

var xs = default(array[17, byte])
let pos = case paramStr(1)
  of "negative": -1
  of "high": high(int)
  of "short": 2
  else: 1
check(xs, pos, paramStr(2) == "store")
echo "finished"
