## Base trusted byte-scanning accelerators (SWAR on native; SSE2/AVX2/AVX-512BW,
## NEON/SVE, RVV on C). Imports ONLY `private/facts` and `trusted/bitcount` (§4.2).
## Callers MUST validate `0 <= first < x.len` and `1 <= K <= 8` before invoking.
import simdfony/private/facts
import simdfony/private/trusted/bitcount

when sizeof(char) != 1:
  {.error: "Simdfony requires 1-byte char".}

# =========================================================================
# Native little-endian 8-byte SWAR (amd64 / arm64)
# =========================================================================
when hasNativeWords:
  const
    swarOnes = 0x0101010101010101'u64
    swarHigh = 0x8080808080808080'u64
    swarLow7 = 0x7f7f7f7f7f7f7f7f'u64

  func toU8Swar[T: byte | char](c: T): byte {.inline.} =
    when T is char:
      byte(ord(c))
    else:
      byte(c)

  func loadWord[T: byte | char](
      x: openArray[T], i: int
  ): uint64 {.inline, requires: i >= 0 and i <= x.len - 8.} =
    cast[ptr uint64](addr x[i])[]

  func swarEq(w, k: uint64): uint64 {.inline.} =
    ## Bit 7 of each byte is 1 iff that byte equals the replicated byte in k.
    let z = w xor k
    not (((z and swarLow7) + swarLow7) or z) and swarHigh

  func swarGe(x, y: uint64): uint64 {.inline.} =
    ## Bit 7 of each byte is 1 iff unsigned x_b >= y_b (zero cross-lane borrow).
    let lo = (x or swarHigh) - (y and swarLow7)
    (((x xor y) and (x xor lo)) xor lo) and swarHigh

  func swarLt(x, y: uint64): uint64 {.inline.} =
    swarGe(x, y) xor swarHigh

  func swarScanUntil*[T: byte | char](
      x: openArray[T], first: int, a, b, below: byte, initSeen: bool
  ): tuple[stop: int, nonAscii: bool] =
    if first < 0 or first > x.len:
      return (stop: x.len, nonAscii: initSeen)
    var i = first
    var seen = initSeen
    let va = uint64(a) * swarOnes
    let vb = uint64(b) * swarOnes
    let vbelow = uint64(below) * swarOnes
    while i <= x.len - 8:
      {.invariant: i >= 0 and i <= x.len.}
      {.assert: i + 8 <= x.len.}
      let w = loadWord(x, i)
      let stops = swarEq(w, va) or swarEq(w, vb) or swarLt(w, vbelow)
      let high = w and swarHigh
      if stops != 0'u64:
        let j = firstSet(stops) shr 3
        let beforeMask = (1'u64 shl (j shl 3)) - 1'u64
        if (high and beforeMask) != 0'u64:
          seen = true
        return (stop: i + j, nonAscii: seen)
      if high != 0'u64:
        seen = true
      i += 8
    while i < x.len:
      let u = toU8Swar(x[i])
      if u == a or u == b or system.`<`(u, below):
        return (stop: i, nonAscii: seen)
      if system.`<=`(128'u8, u):
        seen = true
      inc i
    (stop: x.len, nonAscii: seen)

  func swarFindAny*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int =
    if first < 0 or first > x.len:
      return -1
    var i = first
    var vk = default(array[K, uint64])
    var km = 0
    while system.`<`(km, K):
      vk[km] = uint64(keys[km]) * swarOnes
      inc km
    while i <= x.len - 8:
      {.invariant: i >= 0 and i <= x.len.}
      {.assert: i + 8 <= x.len.}
      let w = loadWord(x, i)
      var m = swarEq(w, vk[0])
      when K >= 2:
        m = m or swarEq(w, vk[1])
      when K >= 3:
        m = m or swarEq(w, vk[2])
      when K >= 4:
        m = m or swarEq(w, vk[3])
      when K >= 5:
        m = m or swarEq(w, vk[4])
      when K >= 6:
        m = m or swarEq(w, vk[5])
      when K >= 7:
        m = m or swarEq(w, vk[6])
      when K >= 8:
        m = m or swarEq(w, vk[7])
      if m != 0'u64:
        return i + (firstSet(m) shr 3)
      i += 8
    while i < x.len:
      let u = toU8Swar(x[i])
      var j = 0
      while system.`<`(j, K):
        if u == keys[j]:
          return i
        inc j
      inc i
    -1

  func swarSkipIn*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int =
    if first < 0 or first > x.len:
      return x.len
    var i = first
    var vk = default(array[K, uint64])
    var km = 0
    while system.`<`(km, K):
      vk[km] = uint64(keys[km]) * swarOnes
      inc km
    while i <= x.len - 8:
      {.invariant: i >= 0 and i <= x.len.}
      {.assert: i + 8 <= x.len.}
      let w = loadWord(x, i)
      var m = swarEq(w, vk[0])
      when K >= 2:
        m = m or swarEq(w, vk[1])
      when K >= 3:
        m = m or swarEq(w, vk[2])
      when K >= 4:
        m = m or swarEq(w, vk[3])
      when K >= 5:
        m = m or swarEq(w, vk[4])
      when K >= 6:
        m = m or swarEq(w, vk[5])
      when K >= 7:
        m = m or swarEq(w, vk[6])
      when K >= 8:
        m = m or swarEq(w, vk[7])
      let stops = m xor swarHigh
      if stops != 0'u64:
        return i + (firstSet(stops) shr 3)
      i += 8
    while i < x.len:
      let u = toU8Swar(x[i])
      var matched = false
      var j = 0
      while system.`<`(j, K):
        if u == keys[j]:
          matched = true
          break
        inc j
      if not matched:
        return i
      inc i
    x.len

  func swarSkipRange*[T: byte | char](x: openArray[T], first: int, lo, hi: byte): int =
    if first < 0 or first > x.len:
      return x.len
    var i = first
    let vlo = uint64(lo) * swarOnes
    let vhi = uint64(hi) * swarOnes
    while i <= x.len - 8:
      {.invariant: i >= 0 and i <= x.len.}
      {.assert: i + 8 <= x.len.}
      let w = loadWord(x, i)
      let stops = swarLt(w, vlo) or swarLt(vhi, w)
      if stops != 0'u64:
        return i + (firstSet(stops) shr 3)
      i += 8
    while i < x.len:
      let u = toU8Swar(x[i])
      if system.`<`(u, lo) or system.`<`(hi, u):
        return i
      inc i
    x.len

  func swarFindByte*[T: byte | char](x: openArray[T], first: int, k: byte): int =
    if first < 0 or first > x.len:
      return -1
    var i = first
    let vk = uint64(k) * swarOnes
    while i <= x.len - 8:
      {.invariant: i >= 0 and i <= x.len.}
      {.assert: i + 8 <= x.len.}
      let hits = swarEq(loadWord(x, i), vk)
      if hits != 0'u64:
        return i + (firstSet(hits) shr 3)
      i += 8
    while i < x.len:
      if toU8Swar(x[i]) == k:
        return i
      inc i
    -1

  func swarCountByte*[T: byte | char](x: openArray[T], first: int, k: byte): int =
    if first < 0 or first > x.len:
      return 0
    var i = first
    let vk = uint64(k) * swarOnes
    result = 0
    while i <= x.len - 8:
      {.invariant: i >= 0 and i <= x.len.}
      {.assert: i + 8 <= x.len.}
      let hits = swarEq(loadWord(x, i), vk)
      result += int(((hits shr 7) * swarOnes) shr 56)
      i += 8
    while i < x.len:
      if toU8Swar(x[i]) == k:
        inc result
      inc i

  func swarIsAscii*[T: byte | char](x: openArray[T], first: int): bool =
    if first < 0 or first > x.len:
      return true
    var i = first
    while i <= x.len - 8:
      {.invariant: i >= 0 and i <= x.len.}
      {.assert: i + 8 <= x.len.}
      if (loadWord(x, i) and swarHigh) != 0'u64:
        return false
      i += 8
    while i < x.len:
      if system.`<=`(128'u8, toU8Swar(x[i])):
        return false
      inc i
    true

# =========================================================================
# C backend: x86-64 SSE2 / AVX2 / AVX-512BW
# =========================================================================
when hasMultiX86:
  func rawValidUtf8(
    p: ptr uint8, n: csize_t
  ): cint {.importc: "sf_utf8_valid", header: "${path}/utf8.h".}

  func x86ValidUtf8*(x: openArray[char]): bool {.inline.} =
    x.len == 0 or rawValidUtf8(cast[ptr uint8](addr x[0]), csize_t(x.len)) != 0

  func rawScanUntilSse2(
    p: ptr uint8, n: csize_t, a, b, below: uint8, outNonAscii: ptr cint
  ): csize_t {.importc: "sf_scan_until_sse2", header: "${path}/bytescan.h".}
  func rawFindAnySse2(
    p: ptr uint8, n: csize_t, keys: ptr uint8, k: csize_t
  ): int {.importc: "sf_find_any_sse2", header: "${path}/bytescan.h".}
  func rawSkipInSse2(
    p: ptr uint8, n: csize_t, keys: ptr uint8, k: csize_t
  ): csize_t {.importc: "sf_skip_in_sse2", header: "${path}/bytescan.h".}
  func rawSkipRangeSse2(
    p: ptr uint8, n: csize_t, lo, hi: uint8
  ): csize_t {.importc: "sf_skip_range_sse2", header: "${path}/bytescan.h".}
  func rawFindByteSse2(
    p: ptr uint8, n: csize_t, k: uint8
  ): int {.importc: "sf_find_byte_sse2", header: "${path}/bytescan.h".}
  func rawCountByteSse2(
    p: ptr uint8, n: csize_t, k: uint8
  ): csize_t {.importc: "sf_count_byte_sse2", header: "${path}/bytescan.h".}
  func rawIsAsciiSse2(
    p: ptr uint8, n: csize_t
  ): cint {.importc: "sf_is_ascii_sse2", header: "${path}/bytescan.h".}

  func rawScanUntilAvx2(
    p: ptr uint8, n: csize_t, a, b, below: uint8, outNonAscii: ptr cint
  ): csize_t {.importc: "sf_scan_until_avx2", header: "${path}/bytescan.h".}
  func rawFindAnyAvx2(
    p: ptr uint8, n: csize_t, keys: ptr uint8, k: csize_t
  ): int {.importc: "sf_find_any_avx2", header: "${path}/bytescan.h".}
  func rawSkipInAvx2(
    p: ptr uint8, n: csize_t, keys: ptr uint8, k: csize_t
  ): csize_t {.importc: "sf_skip_in_avx2", header: "${path}/bytescan.h".}
  func rawSkipRangeAvx2(
    p: ptr uint8, n: csize_t, lo, hi: uint8
  ): csize_t {.importc: "sf_skip_range_avx2", header: "${path}/bytescan.h".}
  func rawFindByteAvx2(
    p: ptr uint8, n: csize_t, k: uint8
  ): int {.importc: "sf_find_byte_avx2", header: "${path}/bytescan.h".}
  func rawCountByteAvx2(
    p: ptr uint8, n: csize_t, k: uint8
  ): csize_t {.importc: "sf_count_byte_avx2", header: "${path}/bytescan.h".}
  func rawIsAsciiAvx2(
    p: ptr uint8, n: csize_t
  ): cint {.importc: "sf_is_ascii_avx2", header: "${path}/bytescan.h".}

  func rawScanUntilAvx512(
    p: ptr uint8, n: csize_t, a, b, below: uint8, outNonAscii: ptr cint
  ): csize_t {.importc: "sf_scan_until_avx512", header: "${path}/bytescan.h".}
  func rawFindAnyAvx512(
    p: ptr uint8, n: csize_t, keys: ptr uint8, k: csize_t
  ): int {.importc: "sf_find_any_avx512", header: "${path}/bytescan.h".}
  func rawSkipInAvx512(
    p: ptr uint8, n: csize_t, keys: ptr uint8, k: csize_t
  ): csize_t {.importc: "sf_skip_in_avx512", header: "${path}/bytescan.h".}
  func rawSkipRangeAvx512(
    p: ptr uint8, n: csize_t, lo, hi: uint8
  ): csize_t {.importc: "sf_skip_range_avx512", header: "${path}/bytescan.h".}
  func rawFindByteAvx512(
    p: ptr uint8, n: csize_t, k: uint8
  ): int {.importc: "sf_find_byte_avx512", header: "${path}/bytescan.h".}
  func rawCountByteAvx512(
    p: ptr uint8, n: csize_t, k: uint8
  ): csize_t {.importc: "sf_count_byte_avx512", header: "${path}/bytescan.h".}
  func rawIsAsciiAvx512(
    p: ptr uint8, n: csize_t
  ): cint {.importc: "sf_is_ascii_avx512", header: "${path}/bytescan.h".}

  func x86ScanUntil16*[T: byte | char](
      x: openArray[T], first, limit: int, a, b, below: byte, initSeen: bool
  ): tuple[stop: int, nonAscii: bool] {.inline.} =
    if first < 0 or first >= limit or limit > system.len(x):
      return (stop: system.len(x), nonAscii: initSeen)
    var hi: cint = 0
    let rel = int(
      rawScanUntilSse2(
        cast[ptr uint8](addr x[first]), csize_t(limit - first), a, b, below, addr hi
      )
    )
    (stop: first + rel, nonAscii: initSeen or (hi != 0))

  func x86ScanUntil32*[T: byte | char](
      x: openArray[T], first: int, a, b, below: byte, initSeen: bool
  ): tuple[stop: int, nonAscii: bool] {.inline.} =
    var hi: cint = 0
    let rel = int(
      rawScanUntilAvx2(
        cast[ptr uint8](addr x[first]),
        csize_t(system.len(x) - first),
        a,
        b,
        below,
        addr hi,
      )
    )
    (stop: first + rel, nonAscii: initSeen or (hi != 0))

  func x86ScanUntil64*[T: byte | char](
      x: openArray[T], first: int, a, b, below: byte, initSeen: bool
  ): tuple[stop: int, nonAscii: bool] {.inline.} =
    var hi: cint = 0
    let rel = int(
      rawScanUntilAvx512(
        cast[ptr uint8](addr x[first]),
        csize_t(system.len(x) - first),
        a,
        b,
        below,
        addr hi,
      )
    )
    (stop: first + rel, nonAscii: initSeen or (hi != 0))

  func x86FindAny16*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int {.inline.} =
    let rel = rawFindAnySse2(
      cast[ptr uint8](addr x[first]),
      csize_t(system.len(x) - first),
      addr keys[0],
      csize_t(K),
    )
    if system.`<`(rel, 0):
      -1
    else:
      first + rel

  func x86FindAny32*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int {.inline.} =
    let rel = rawFindAnyAvx2(
      cast[ptr uint8](addr x[first]),
      csize_t(system.len(x) - first),
      addr keys[0],
      csize_t(K),
    )
    if system.`<`(rel, 0):
      -1
    else:
      first + rel

  func x86FindAny64*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int {.inline.} =
    let rel = rawFindAnyAvx512(
      cast[ptr uint8](addr x[first]),
      csize_t(system.len(x) - first),
      addr keys[0],
      csize_t(K),
    )
    if system.`<`(rel, 0):
      -1
    else:
      first + rel

  func x86SkipIn16*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int {.inline.} =
    first +
      int(
        rawSkipInSse2(
          cast[ptr uint8](addr x[first]),
          csize_t(system.len(x) - first),
          addr keys[0],
          csize_t(K),
        )
      )

  func x86SkipIn32*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int {.inline.} =
    first +
      int(
        rawSkipInAvx2(
          cast[ptr uint8](addr x[first]),
          csize_t(system.len(x) - first),
          addr keys[0],
          csize_t(K),
        )
      )

  func x86SkipIn64*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int {.inline.} =
    first +
      int(
        rawSkipInAvx512(
          cast[ptr uint8](addr x[first]),
          csize_t(system.len(x) - first),
          addr keys[0],
          csize_t(K),
        )
      )

  func x86SkipRange16*[T: byte | char](
      x: openArray[T], first: int, lo, hi: byte
  ): int {.inline.} =
    first +
      int(
        rawSkipRangeSse2(
          cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), lo, hi
        )
      )

  func x86SkipRange32*[T: byte | char](
      x: openArray[T], first: int, lo, hi: byte
  ): int {.inline.} =
    first +
      int(
        rawSkipRangeAvx2(
          cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), lo, hi
        )
      )

  func x86SkipRange64*[T: byte | char](
      x: openArray[T], first: int, lo, hi: byte
  ): int {.inline.} =
    first +
      int(
        rawSkipRangeAvx512(
          cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), lo, hi
        )
      )

  func x86FindByte16*[T: byte | char](
      x: openArray[T], first: int, k: byte
  ): int {.inline.} =
    let rel =
      rawFindByteSse2(cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), k)
    if system.`<`(rel, 0):
      -1
    else:
      first + rel

  func x86FindByte32*[T: byte | char](
      x: openArray[T], first: int, k: byte
  ): int {.inline.} =
    let rel =
      rawFindByteAvx2(cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), k)
    if system.`<`(rel, 0):
      -1
    else:
      first + rel

  func x86FindByte64*[T: byte | char](
      x: openArray[T], first: int, k: byte
  ): int {.inline.} =
    let rel = rawFindByteAvx512(
      cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), k
    )
    if system.`<`(rel, 0):
      -1
    else:
      first + rel

  func x86CountByte16*[T: byte | char](
      x: openArray[T], first: int, k: byte
  ): int {.inline.} =
    int(
      rawCountByteSse2(
        cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), k
      )
    )

  func x86CountByte32*[T: byte | char](
      x: openArray[T], first: int, k: byte
  ): int {.inline.} =
    int(
      rawCountByteAvx2(
        cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), k
      )
    )

  func x86CountByte64*[T: byte | char](
      x: openArray[T], first: int, k: byte
  ): int {.inline.} =
    int(
      rawCountByteAvx512(
        cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), k
      )
    )

  func x86IsAscii16*[T: byte | char](x: openArray[T], first: int): bool {.inline.} =
    rawIsAsciiSse2(cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first)) != 0

  func x86IsAscii32*[T: byte | char](x: openArray[T], first: int): bool {.inline.} =
    rawIsAsciiAvx2(cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first)) != 0

  func x86IsAscii64*[T: byte | char](x: openArray[T], first: int): bool {.inline.} =
    rawIsAsciiAvx512(cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first)) != 0

# =========================================================================
# C backend: Arm64 NEON
# =========================================================================
when hasCNeon:
  func rawScanUntilNeon(
    p: ptr uint8, n: csize_t, a, b, below: uint8, outNonAscii: ptr cint
  ): csize_t {.importc: "sf_scan_until_neon", header: "${path}/bytescan.h".}
  func rawFindAnyNeon(
    p: ptr uint8, n: csize_t, keys: ptr uint8, k: csize_t
  ): int {.importc: "sf_find_any_neon", header: "${path}/bytescan.h".}
  func rawSkipInNeon(
    p: ptr uint8, n: csize_t, keys: ptr uint8, k: csize_t
  ): csize_t {.importc: "sf_skip_in_neon", header: "${path}/bytescan.h".}
  func rawSkipRangeNeon(
    p: ptr uint8, n: csize_t, lo, hi: uint8
  ): csize_t {.importc: "sf_skip_range_neon", header: "${path}/bytescan.h".}
  func rawFindByteNeon(
    p: ptr uint8, n: csize_t, k: uint8
  ): int {.importc: "sf_find_byte_neon", header: "${path}/bytescan.h".}
  func rawCountByteNeon(
    p: ptr uint8, n: csize_t, k: uint8
  ): csize_t {.importc: "sf_count_byte_neon", header: "${path}/bytescan.h".}
  func rawIsAsciiNeon(
    p: ptr uint8, n: csize_t
  ): cint {.importc: "sf_is_ascii_neon", header: "${path}/bytescan.h".}

  func neonScanUntil16*[T: byte | char](
      x: openArray[T], first: int, a, b, below: byte, initSeen: bool
  ): tuple[stop: int, nonAscii: bool] {.inline.} =
    var hi: cint = 0
    let rel = int(
      rawScanUntilNeon(
        cast[ptr uint8](addr x[first]),
        csize_t(system.len(x) - first),
        a,
        b,
        below,
        addr hi,
      )
    )
    (stop: first + rel, nonAscii: initSeen or (hi != 0))

  func neonFindAny16*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int {.inline.} =
    let rel = rawFindAnyNeon(
      cast[ptr uint8](addr x[first]),
      csize_t(system.len(x) - first),
      addr keys[0],
      csize_t(K),
    )
    if system.`<`(rel, 0):
      -1
    else:
      first + rel

  func neonSkipIn16*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int {.inline.} =
    first +
      int(
        rawSkipInNeon(
          cast[ptr uint8](addr x[first]),
          csize_t(system.len(x) - first),
          addr keys[0],
          csize_t(K),
        )
      )

  func neonSkipRange16*[T: byte | char](
      x: openArray[T], first: int, lo, hi: byte
  ): int {.inline.} =
    first +
      int(
        rawSkipRangeNeon(
          cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), lo, hi
        )
      )

  func neonFindByte16*[T: byte | char](
      x: openArray[T], first: int, k: byte
  ): int {.inline.} =
    let rel =
      rawFindByteNeon(cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), k)
    if system.`<`(rel, 0):
      -1
    else:
      first + rel

  func neonCountByte16*[T: byte | char](
      x: openArray[T], first: int, k: byte
  ): int {.inline.} =
    int(
      rawCountByteNeon(
        cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), k
      )
    )

  func neonIsAscii16*[T: byte | char](x: openArray[T], first: int): bool {.inline.} =
    rawIsAsciiNeon(cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first)) != 0

# =========================================================================
# C backend: Arm64 Linux SVE (only when -d:simdfonyScalable)
# =========================================================================
when hasCSve:
  {.passC: "-DSF_ENABLE_SVE".}

  func rawScanUntilSve(
    p: ptr uint8, n: csize_t, a, b, below: uint8, outNonAscii: ptr cint
  ): csize_t {.importc: "sf_scan_until_sve", header: "${path}/bytescan.h".}
  func rawFindAnySve(
    p: ptr uint8, n: csize_t, keys: ptr uint8, k: csize_t
  ): int {.importc: "sf_find_any_sve", header: "${path}/bytescan.h".}
  func rawSkipInSve(
    p: ptr uint8, n: csize_t, keys: ptr uint8, k: csize_t
  ): csize_t {.importc: "sf_skip_in_sve", header: "${path}/bytescan.h".}
  func rawSkipRangeSve(
    p: ptr uint8, n: csize_t, lo, hi: uint8
  ): csize_t {.importc: "sf_skip_range_sve", header: "${path}/bytescan.h".}
  func rawFindByteSve(
    p: ptr uint8, n: csize_t, k: uint8
  ): int {.importc: "sf_find_byte_sve", header: "${path}/bytescan.h".}
  func rawCountByteSve(
    p: ptr uint8, n: csize_t, k: uint8
  ): csize_t {.importc: "sf_count_byte_sve", header: "${path}/bytescan.h".}
  func rawIsAsciiSve(
    p: ptr uint8, n: csize_t
  ): cint {.importc: "sf_is_ascii_sve", header: "${path}/bytescan.h".}

  func sveScanUntil*[T: byte | char](
      x: openArray[T], first: int, a, b, below: byte, initSeen: bool
  ): tuple[stop: int, nonAscii: bool] {.inline.} =
    var hi: cint = 0
    let rel = int(
      rawScanUntilSve(
        cast[ptr uint8](addr x[first]),
        csize_t(system.len(x) - first),
        a,
        b,
        below,
        addr hi,
      )
    )
    (stop: first + rel, nonAscii: initSeen or (hi != 0))

  func sveFindAny*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int {.inline.} =
    let rel = rawFindAnySve(
      cast[ptr uint8](addr x[first]),
      csize_t(system.len(x) - first),
      addr keys[0],
      csize_t(K),
    )
    if system.`<`(rel, 0):
      -1
    else:
      first + rel

  func sveSkipIn*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int {.inline.} =
    first +
      int(
        rawSkipInSve(
          cast[ptr uint8](addr x[first]),
          csize_t(system.len(x) - first),
          addr keys[0],
          csize_t(K),
        )
      )

  func sveSkipRange*[T: byte | char](
      x: openArray[T], first: int, lo, hi: byte
  ): int {.inline.} =
    first +
      int(
        rawSkipRangeSve(
          cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), lo, hi
        )
      )

  func sveFindByte*[T: byte | char](
      x: openArray[T], first: int, k: byte
  ): int {.inline.} =
    let rel =
      rawFindByteSve(cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), k)
    if system.`<`(rel, 0):
      -1
    else:
      first + rel

  func sveCountByte*[T: byte | char](
      x: openArray[T], first: int, k: byte
  ): int {.inline.} =
    int(
      rawCountByteSve(cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), k)
    )

  func sveIsAscii*[T: byte | char](x: openArray[T], first: int): bool {.inline.} =
    rawIsAsciiSve(cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first)) != 0

# =========================================================================
# C backend: RISC-V 64 RVV (only when -d:simdfonyScalable)
# =========================================================================
when hasCRvv:
  func rawScanUntilRvv(
    p: ptr uint8, n: csize_t, a, b, below: uint8, outNonAscii: ptr cint
  ): csize_t {.importc: "sf_scan_until_rvv", header: "${path}/bytescan.h".}
  func rawFindAnyRvv(
    p: ptr uint8, n: csize_t, keys: ptr uint8, k: csize_t
  ): int {.importc: "sf_find_any_rvv", header: "${path}/bytescan.h".}
  func rawSkipInRvv(
    p: ptr uint8, n: csize_t, keys: ptr uint8, k: csize_t
  ): csize_t {.importc: "sf_skip_in_rvv", header: "${path}/bytescan.h".}
  func rawSkipRangeRvv(
    p: ptr uint8, n: csize_t, lo, hi: uint8
  ): csize_t {.importc: "sf_skip_range_rvv", header: "${path}/bytescan.h".}
  func rawFindByteRvv(
    p: ptr uint8, n: csize_t, k: uint8
  ): int {.importc: "sf_find_byte_rvv", header: "${path}/bytescan.h".}
  func rawCountByteRvv(
    p: ptr uint8, n: csize_t, k: uint8
  ): csize_t {.importc: "sf_count_byte_rvv", header: "${path}/bytescan.h".}
  func rawIsAsciiRvv(
    p: ptr uint8, n: csize_t
  ): cint {.importc: "sf_is_ascii_rvv", header: "${path}/bytescan.h".}

  func rvvScanUntil*[T: byte | char](
      x: openArray[T], first: int, a, b, below: byte, initSeen: bool
  ): tuple[stop: int, nonAscii: bool] {.inline.} =
    var hi: cint = 0
    let rel = int(
      rawScanUntilRvv(
        cast[ptr uint8](addr x[first]),
        csize_t(system.len(x) - first),
        a,
        b,
        below,
        addr hi,
      )
    )
    (stop: first + rel, nonAscii: initSeen or (hi != 0))

  func rvvFindAny*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int {.inline.} =
    let rel = rawFindAnyRvv(
      cast[ptr uint8](addr x[first]),
      csize_t(system.len(x) - first),
      addr keys[0],
      csize_t(K),
    )
    if system.`<`(rel, 0):
      -1
    else:
      first + rel

  func rvvSkipIn*[K: static[int], T: byte | char](
      x: openArray[T], first: int, keys: array[K, byte]
  ): int {.inline.} =
    first +
      int(
        rawSkipInRvv(
          cast[ptr uint8](addr x[first]),
          csize_t(system.len(x) - first),
          addr keys[0],
          csize_t(K),
        )
      )

  func rvvSkipRange*[T: byte | char](
      x: openArray[T], first: int, lo, hi: byte
  ): int {.inline.} =
    first +
      int(
        rawSkipRangeRvv(
          cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), lo, hi
        )
      )

  func rvvFindByte*[T: byte | char](
      x: openArray[T], first: int, k: byte
  ): int {.inline.} =
    let rel =
      rawFindByteRvv(cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), k)
    if system.`<`(rel, 0):
      -1
    else:
      first + rel

  func rvvCountByte*[T: byte | char](
      x: openArray[T], first: int, k: byte
  ): int {.inline.} =
    int(
      rawCountByteRvv(cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first), k)
    )

  func rvvIsAscii*[T: byte | char](x: openArray[T], first: int): bool {.inline.} =
    rawIsAsciiRvv(cast[ptr uint8](addr x[first]), csize_t(system.len(x) - first)) != 0
