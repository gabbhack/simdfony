## Standalone T3b example: single-pass JSON-style structural byte classification
## and cross-chunk carry propagation using `simdfony/packs` and `simdfony/blocks` (§7.4).
import std/[assertions, syncio]
import simdfony/[packs, blocks]

type MaskScanState = object
  oddBackslashes: bool
  insideString: bool

proc collectStructural(
    chunk: openArray[char],
    baseOffset: int,
    state: var MaskScanState,
    positions: var seq[int],
) =
  const
    quoteByte = 0x22'u8
    slashByte = 0x5C'u8
    punctKeys = [byte('{'), byte('}'), byte('['), byte(']'), byte(','), byte(':')]
  let quoteV = U8x16.splat(quoteByte)
  let slashV = U8x16.splat(slashByte)
  for offset, part in chunk.activePacks(U8x16):
    let quote = part.eq(quoteV)
    let slash = part.eq(slashV)
    let punct = part.inSet(punctKeys)
    let (followers, nextOdd) = oddRunFollowers(slash, state.oddBackslashes)
    state.oddBackslashes = nextOdd
    let quotes = quote and (not followers)
    let (insideAfter, nextInside) = prefixXor(quotes, state.insideString)
    state.insideString = nextInside
    let structural = punct and (not insideAfter)
    for j in structural.trueLanes:
      positions.add(baseOffset + offset + j)

proc main() =
  let sample = "{\"a\":\"x,y\",\"b\":[1,2]}"
  var state = default(MaskScanState)
  var whole: seq[int] = @[]
  collectStructural(sample, 0, state, whole)
  assert whole == @[0, 4, 10, 14, 15, 17, 19, 20]
  assert not state.oddBackslashes and not state.insideString

  # Stream the same document in two chunks and confirm identical positions
  var streamedState = default(MaskScanState)
  var streamed: seq[int] = @[]
  const split = 7
  collectStructural(sample.toOpenArray(0, split - 1), 0, streamedState, streamed)
  collectStructural(
    sample.toOpenArray(split, sample.len - 1), split, streamedState, streamed
  )
  assert streamed == whole
  echo "v2_text_masks ok: ", whole.len, " structural bytes"

main()
