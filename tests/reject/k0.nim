# EXPECT: key set size K must be in 1..8
## Negative compile-time test (§7.2, §10.4):
## Empty key set `K = 0` MUST be rejected at compile time.
import simdfony/bytes

let buf = [0x61'u8, 0x62'u8]
discard findAnyByte(buf, 0, default(array[0, byte]))
