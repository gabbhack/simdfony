# EXPECT: ambiguous call
## Negative compile-time test (§4.3, §10.4, §11.5):
## Unannotated empty array literal `[]` MUST be rejected as an ambiguous call.
import simdfony/bytes

discard findByte([], 0, 13'u8)
