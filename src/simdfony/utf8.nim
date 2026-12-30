## UTF-8 validation for complete strings and character slices.
from std/unicode import validateUtf8
import simdfony/private/facts
when hasMultiX86:
  from simdfony/private/trusted/bytescan import x86ValidUtf8

func isValidUtf8*(x: openArray[char]): bool =
  ## Empty input is valid. An incomplete final sequence is invalid.
  when hasMultiX86:
    if x.len >= 64:
      return x86ValidUtf8(x)
  validateUtf8(x) == -1
