## Byte slice scanning, search, counting, ASCII checks, and in-place filtering (§4.3, §7).
## Every read operation takes mandatory `first: int` and provides both `openArray[byte]`
## and `openArray[char]` overloads (zero allocations, zero whole-slice copies).
import simdfony/execution
import simdfony/byte_types
import simdfony/private/validation
import simdfony/private/bytes_impl
import simdfony/private/scan_impl
import simdfony/private/trusted/filter

export ByteRun, ByteCmp

when sizeof(char) != 1:
  {.error: "Simdfony requires 1-byte char".}

# --- 1. scanUntil2OrBelow ---

func scanUntil2OrBelowWith*(exec: Execution; x: openArray[byte]; first: int;
                            a, b, below: byte): ByteRun {.inline.} =
  ## Find the first index `>= first` where `u == a`, `u == b`, or `u < below`,
  ## or `x.len` if none. `nonAscii` tracks any byte `>= 128` strictly in `[first, stop)`.
  requireFirst(system.len(x), first)
  scanUntil2OrBelowImpl(exec, x, first, a, b, below)

func scanUntil2OrBelowWith*(exec: Execution; x: openArray[char]; first: int;
                            a, b, below: byte): ByteRun {.inline.} =
  requireFirst(system.len(x), first)
  scanUntil2OrBelowImpl(exec, x, first, a, b, below)

func scanUntil2OrBelow*(x: openArray[byte]; first: int;
                        a, b, below: byte): ByteRun {.inline.} =
  requireFirst(system.len(x), first)
  scanUntil2OrBelowAutoImpl(x, first, a, b, below)

func scanUntil2OrBelow*(x: openArray[char]; first: int;
                        a, b, below: byte): ByteRun {.inline.} =
  requireFirst(system.len(x), first)
  scanUntil2OrBelowAutoImpl(x, first, a, b, below)

# --- 2. findAnyByte ---

func findAnyByteWith*[K: static[int]](exec: Execution; x: openArray[byte]; first: int;
                                      keys: array[K, byte]): int {.inline.} =
  ## Return the first index `>= first` whose byte is in `keys` (`1 <= K <= 8`), or `-1`.
  when K < 1 or K > 8:
    {.error: "Simdfony: key set size K must be in 1..8".}
  requireFirst(system.len(x), first)
  findAnyByteImpl(exec, x, first, keys)

func findAnyByteWith*[K: static[int]](exec: Execution; x: openArray[char]; first: int;
                                      keys: array[K, byte]): int {.inline.} =
  when K < 1 or K > 8:
    {.error: "Simdfony: key set size K must be in 1..8".}
  requireFirst(system.len(x), first)
  findAnyByteImpl(exec, x, first, keys)

func findAnyByte*[K: static[int]](x: openArray[byte]; first: int;
                                  keys: array[K, byte]): int {.inline.} =
  when K < 1 or K > 8:
    {.error: "Simdfony: key set size K must be in 1..8".}
  requireFirst(system.len(x), first)
  findAnyByteAutoImpl(x, first, keys)

func findAnyByte*[K: static[int]](x: openArray[char]; first: int;
                                  keys: array[K, byte]): int {.inline.} =
  when K < 1 or K > 8:
    {.error: "Simdfony: key set size K must be in 1..8".}
  requireFirst(system.len(x), first)
  findAnyByteAutoImpl(x, first, keys)

# --- 3. skipWhileIn ---

func skipWhileInWith*[K: static[int]](exec: Execution; x: openArray[byte]; first: int;
                                      keys: array[K, byte]): int {.inline.} =
  ## Return the first index `>= first` whose byte is NOT in `keys` (`1 <= K <= 8`), or `x.len`.
  when K < 1 or K > 8:
    {.error: "Simdfony: key set size K must be in 1..8".}
  requireFirst(system.len(x), first)
  skipWhileInImpl(exec, x, first, keys)

func skipWhileInWith*[K: static[int]](exec: Execution; x: openArray[char]; first: int;
                                      keys: array[K, byte]): int {.inline.} =
  when K < 1 or K > 8:
    {.error: "Simdfony: key set size K must be in 1..8".}
  requireFirst(system.len(x), first)
  skipWhileInImpl(exec, x, first, keys)

func skipWhileIn*[K: static[int]](x: openArray[byte]; first: int;
                                  keys: array[K, byte]): int {.inline.} =
  when K < 1 or K > 8:
    {.error: "Simdfony: key set size K must be in 1..8".}
  requireFirst(system.len(x), first)
  skipWhileInAutoImpl(x, first, keys)

func skipWhileIn*[K: static[int]](x: openArray[char]; first: int;
                                  keys: array[K, byte]): int {.inline.} =
  when K < 1 or K > 8:
    {.error: "Simdfony: key set size K must be in 1..8".}
  requireFirst(system.len(x), first)
  skipWhileInAutoImpl(x, first, keys)

# --- 4. skipWhileInRange ---

func skipWhileInRangeWith*(exec: Execution; x: openArray[byte]; first: int;
                           lo, hi: byte): int {.inline.} =
  ## Return the first index `>= first` outside inclusive `[lo, hi]`, or `x.len`.
  ## Rejects `lo > hi` with `invalid-range` even on an empty suffix.
  requireFirst(system.len(x), first)
  requireByteRange(lo, hi)
  skipWhileInRangeImpl(exec, x, first, lo, hi)

func skipWhileInRangeWith*(exec: Execution; x: openArray[char]; first: int;
                           lo, hi: byte): int {.inline.} =
  requireFirst(system.len(x), first)
  requireByteRange(lo, hi)
  skipWhileInRangeImpl(exec, x, first, lo, hi)

func skipWhileInRange*(x: openArray[byte]; first: int;
                       lo, hi: byte): int {.inline.} =
  requireFirst(system.len(x), first)
  requireByteRange(lo, hi)
  skipWhileInRangeAutoImpl(x, first, lo, hi)

func skipWhileInRange*(x: openArray[char]; first: int;
                       lo, hi: byte): int {.inline.} =
  requireFirst(system.len(x), first)
  requireByteRange(lo, hi)
  skipWhileInRangeAutoImpl(x, first, lo, hi)

# --- 5. findByte ---

func findByteWith*(exec: Execution; x: openArray[byte]; first: int; k: byte): int {.inline.} =
  ## Return the first index `>= first` equal to `k`, or `-1`.
  requireFirst(system.len(x), first)
  findByteImpl(exec, x, first, k)

func findByteWith*(exec: Execution; x: openArray[char]; first: int; k: byte): int {.inline.} =
  requireFirst(system.len(x), first)
  findByteImpl(exec, x, first, k)

func findByte*(x: openArray[byte]; first: int; k: byte): int {.inline.} =
  requireFirst(system.len(x), first)
  findByteAutoImpl(x, first, k)

func findByte*(x: openArray[char]; first: int; k: byte): int {.inline.} =
  requireFirst(system.len(x), first)
  findByteAutoImpl(x, first, k)

# --- 6. countByte ---

func countByteWith*(exec: Execution; x: openArray[byte]; first: int; k: byte): int {.inline.} =
  ## Return the count of bytes equal to `k` in `[first, x.len)`.
  requireFirst(system.len(x), first)
  countByteImpl(exec, x, first, k)

func countByteWith*(exec: Execution; x: openArray[char]; first: int; k: byte): int {.inline.} =
  requireFirst(system.len(x), first)
  countByteImpl(exec, x, first, k)

func countByte*(x: openArray[byte]; first: int; k: byte): int {.inline.} =
  countByteWith(autoSelect, x, first, k)

func countByte*(x: openArray[char]; first: int; k: byte): int {.inline.} =
  countByteWith(autoSelect, x, first, k)

# --- 7. isAscii ---

func isAsciiWith*(exec: Execution; x: openArray[byte]; first: int): bool {.inline.} =
  ## Return `true` iff every byte in `[first, x.len)` is `< 128` (including NUL).
  requireFirst(system.len(x), first)
  isAsciiImpl(exec, x, first)

func isAsciiWith*(exec: Execution; x: openArray[char]; first: int): bool {.inline.} =
  requireFirst(system.len(x), first)
  isAsciiImpl(exec, x, first)

func isAscii*(x: openArray[byte]; first: int): bool {.inline.} =
  isAsciiWith(autoSelect, x, first)

func isAscii*(x: openArray[char]; first: int): bool {.inline.} =
  isAsciiWith(autoSelect, x, first)

# --- 8. In-place byte filtering (thin wrappers over trusted/filter) ---

func keepBytesWith*[op: static[ByteCmp]](exec: Execution; x: var openArray[byte];
                                         k: byte): int {.inline.} =
  ## Keep bytes satisfying unsigned `value op k` in a stable prefix; return prefix length.
  keepBytesImpl[op](exec, x, k)

func keepBytes*[op: static[ByteCmp]](x: var openArray[byte]; k: byte): int {.inline.} =
  keepBytesImpl[op](autoSelect, x, k)

func removeByteWith*(exec: Execution; x: var openArray[byte]; k: byte): int {.inline.} =
  ## Thin wrapper over `keepBytesWith[byteNe]`.
  keepBytesImpl[byteNe](exec, x, k)

func removeByte*(x: var openArray[byte]; k: byte): int {.inline.} =
  ## Thin wrapper over `keepBytes[byteNe]`.
  keepBytesImpl[byteNe](autoSelect, x, k)
