## Shared value types for byte slice scanning and filtering.
## Re-exported publicly by `simdfony/bytes`.

type
  ByteRun* = tuple[stop: int, nonAscii: bool]
  ByteCmp* = enum
    byteEq
    byteNe
    byteLt
    byteLe
    byteGt
    byteGe
