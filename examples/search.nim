import simdfony, std/syncio

# Index of the first CR or LF. Offsets and lane indices count elements.
func endOfLine(xs: openArray[byte]): int =
  let cr = U8s.splat(13'u8)
  let lf = U8s.splat(10'u8)
  for offset, v, active in xs.packs(U8s):
    let matches = v.eq(cr) or v.eq(lf)
    let j = (matches and active).firstTrue
    if j >= 0: return offset + j
  -1

echo endOfLine([65'u8, 66'u8, 13'u8, 10'u8])
