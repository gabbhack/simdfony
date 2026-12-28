## Find the first invalid character in a string of hexadecimal digits.
import std/[assertions, syncio]
import simdfony/[blocks, packs]

func firstInvalid(text: string): int =
  for offset, part in text.activePacks(U8x16):
    let digits = part.inRange(byte('0'), byte('9'))
    let lower = part.inRange(byte('a'), byte('f'))
    let upper = part.inRange(byte('A'), byte('F'))
    let bad = not (digits or lower or upper)
    if bad.any:
      return offset + bad.firstTrue
  return -1

assert firstInvalid("e4492A") == -1
assert firstInvalid("e4492G") == 5
assert firstInvalid("0123456789abcdefZ") == 16
echo "Invalid digit at byte ", firstInvalid("e4492G")
