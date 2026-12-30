## Whole-slice UTF-8 validation across SSE2 blocks and short tails.
import std/[assertions, syncio]
from std/unicode import validateUtf8
import simdfony/utf8

proc check(sample: string, valid: bool) =
  if isValidUtf8(sample) != valid:
    failedAssertImpl("short UTF-8 mismatch")
  var buf = default(array[128, char])
  for start in 0 .. 15:
    # Vary both the alignment and the split within the last UTF-8 sequence.
    let pos = 80
    for i in 0 ..< sample.len:
      buf[pos + i] = sample[i]
    let last = pos + sample.len - 1
    let x = buf.toOpenArray(start, last)
    if isValidUtf8(x) != valid:
      failedAssertImpl("UTF-8 at end of slice")
    if isValidUtf8(buf.toOpenArray(start, buf.high)) != valid:
      failedAssertImpl("UTF-8 followed by ASCII")
    for stop in pos ..< last:
      let prefix = buf.toOpenArray(start, stop)
      if isValidUtf8(prefix) != (validateUtf8(prefix) == -1):
        failedAssertImpl("UTF-8 prefix mismatch")

for sample in [
  "", "\x00\x7f", "\xc2\x80", "\xdf\xbf", "\xe0\xa0\x80", "\xed\x9f\xbf",
  "\xef\xbf\xbf", "\xf0\x90\x80\x80", "\xf4\x8f\xbf\xbf", "Привет 🌍漢字",
]:
  check(sample, true)
for sample in [
  "\x80", "\xbf", "\xc0\x80", "\xc1\xbf", "\xc2", "\xc2\xc2\x80", "\xe0\x9f\xbf",
  "\xed\xa0\x80", "\xed\xbf\xbf", "\xf0\x8f\xbf\xbf", "\xf4\x90\x80\x80",
  "\xf5\x80\x80\x80", "\xff", "\xf0\x90\x80", "\xe1\x80A", "\xc2\x80\x80",
]:
  check(sample, false)
echo "utf8_validation ok"
