import simdfony, std/syncio

# Index of the first CR or LF. Mask inactive zero-padded tail lanes explicitly.
func endOfLine(xs: openArray[byte]): int =
  let cr = splat(U8s, 13'u8)
  let lf = splat(U8s, 10'u8)
  var i = 0
  while i < xs.len:
    let blockData = loadPart(U8s, xs, i)
    let m = eq(blockData.value, cr) or eq(blockData.value, lf)
    let j = firstTrue(m and firstN(U8s, blockData.count))
    if j >= 0: return i + j
    i += blockData.count
  return -1

echo endOfLine([65'u8, 66'u8, 13'u8, 10'u8])
