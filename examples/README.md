# Examples

Each file is a complete program. In a [project with Simdfony](../docs/guide.md),
try `nimony c -r stereo.nim`. From a checkout, run
`nimony c --path:src -r examples/stereo.nim`.

## Sound

- [Swap stereo channels](stereo.nim) · `loadInterleaved`, `storeInterleaved`
- [Mix two tracks](mix_tracks.nim) · `axpy`, `tryAxpy`
- [Find the first clipped sample](first_clip.nim) · `findBlocks`
- [Limit the volume](limit_volume.nim) · `mapBlocks`, `clamp`
- [Add an echo](echo_buffer.nim) · `tryAxpyWithin`
- [Fade out a track](fade_out.nim) · `simdLoop`
- [Build a drum pattern](drum_pattern.nim) · `expand`

## Text

- [Find the next comma](find_comma.nim) · `findByteWith`
- [Read a header value](header_value.nim) · `skipWhileIn`, `findAnyByte`
- [Scan a quoted field](text_scan.nim) · `skipWhileInRange`, `scanUntil2OrBelow`, `isValidUtf8`
- [Locate line breaks](line_breaks.nim) · `activePacks`, `toBitMask`, `trueLanes`
- [Ignore quoted punctuation](text_masks.nim) · `oddRunFollowers`, `prefixXor`
- [Check hexadecimal digits](hex_color.nim) · `inRange`, `firstTrue`

## Masks and buffers

- [Read two messages](compress_mask.nim) · `fromBitMask`, `compress`
- [Remove padding](compact_name.nim) · `removeByte`
- [Normalize line endings](strip_cr.nim) · `removeByte`, `countByte`
- [Keep phone digits](keep_digits.nim) · `keepBlocks`
- [Group priority events](priority_queue.nim) · `partitionBlocks`

## Pixels

- [Convert RGBA to BGRA](swap_rb.nim) · `swizzle`
- [Switch palettes](palette.nim) · `prepareGather`, `tryGather`
- [Store a half-precision pixel](half_pixel.nim) · `toHalfBitsInto`, `fromHalfBitsInto`
- [Measure mean brightness](brightness.nim) · `foldBlocks`, `reduceAddAs`

## Arithmetic

- [Compare dot products](dot_precision.nim) · `dotOrdered`, `dotWide`
- [Smooth a signal](smooth_signal.nim) · `F32x4.dot`
