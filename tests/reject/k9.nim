# EXPECT: key set size K must be in 1..8
## Negative compile-time test (§7.2, §10.4):
## Oversized key set `K = 9` MUST be rejected at compile time.
import simdfony/bytes

let buf = [0x61'u8, 0x62'u8]
discard skipWhileIn(buf, 0, [1'u8, 2, 3, 4, 5, 6, 7, 8, 9])
