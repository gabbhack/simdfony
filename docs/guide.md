# Get started

Simdfony works with ordinary strings and arrays in Nimony. Start with a
slice operation when you need one result, such as the first comma in a row.
Use a pack when you want to decide what happens at each position.

## Install

Use Nimony and Pnak from the revision in
[nimony.rev](https://github.com/gabbhack/simdfony/blob/main/nimony.rev).
For Linux x86-64, the repository can build both tools for you. Install Git,
curl, tar, xz and a C toolchain, then run these commands in Bash.

```sh
git clone https://github.com/gabbhack/simdfony.git
cd simdfony
tools/bootstrap.sh --profile PIN
export PATH="$PWD/.tools/pin/nimony/bin:$PATH"
```

If you are working in the checkout, try
`nimony c --path:src -r examples/text_masks.nim`. It finds eight structural bytes.
For a new project, run the following in a separate empty directory.

```sh
echo 'requires "https://github.com/gabbhack/simdfony"' >> app.nimble
pnak fetch
```

For an existing project, add the same requirement to its manifest and run
`pnak fetch`. The Pnak installation supplies the import path for you.

## Read two messages

Save this as `message.nim` in the project and run `nimony c -r message.nim`.
Each lane holds one byte. A set bit selects the byte at that position, with
bit 0 on the first byte of the input.

```nim
import std/syncio
import simdfony/packs

const label = "S2i02m6d1f2o2n8y"
var data: array[16, byte]
for i in 0 ..< label.len:
  data[i] = byte(label[i])

let input = U8x16.load(data, 0)
let mask = U8x16.fromBitMask(0xAAA5'u64)
let output = compress(input, mask)
for i in 0 ..< mask.countTrue:
  stdout.write(char(output[i]))
echo ""
```

The program prints `Simdfony`. Replace `0xAAA5` with `0x555A` to read
`20261228` from the same input. The first mask selects the letters and the
second selects the digits. A mask describes positions. For a different
input, build the mask with a comparison such as `input.ne(U8x16.splat(byte('.')))`.

`compress` preserves the order of the selected bytes and sets the remaining
lanes to zero. A `U8x16` always contains 16 lanes. The compiler can implement
that operation with several instructions or a scalar loop. The
[complete program](../examples/compress_mask.nim) checks the unused lanes.

## Filter in place

When the only goal is to remove a byte, use `removeByte`. It moves the
retained bytes to the start of the buffer and returns their count.

```nim
import std/syncio
import simdfony

var data = [byte('a'), 13, 10, byte('b'), 13, 10]
let used = removeByte(data, 13'u8)
echo used
```

The buffer still has six positions. Only the first four now belong to the
result. Pass that prefix to the next operation, as in
[strip_cr.nim](../examples/strip_cr.nim). The last two bytes have no
specified value.

On a supported x86-64 C build with AVX-512 VBMI2, Simdfony can process 64
bytes per iteration. A comparison sets a bit for each byte to keep.
For a mixed block, `VPCOMPRESSB` packs those bytes together. The number of
set bits tells the next store where to begin. The
[implementation](https://github.com/gabbhack/simdfony/blob/main/src/simdfony/private/trusted/filter.h)
reads the full block before writing. Short inputs such as this one take the
scalar path.

## Find a delimiter

`findByte` takes a starting offset and returns a byte index from the start
of the original input. It returns `-1` for a miss. Check the result before
using it to resume a search.

```nim
import std/syncio
import simdfony

let row = "0123456789abcdefred,green,blue,!"
let pos = findByteWith(max128, row, 0, byte(','))
if pos >= 0:
  echo pos
  echo findByte(row, pos + 1, byte(','))
```

This prints `19` and `25`. On the x86-64 C backend with SSE2, the first
16 scalar checks find no comma. The next comparison tests 16 bytes together.

```text
Offset     16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31
Input       r  e  d  ,  g  r  e  e  n  ,  b  l  u  e  ,  !
PCMPEQB    00 00 00 FF 00 00 00 00 00 FF 00 00 00 00 FF 00
PMOVMSKB    0  0  0  1  0  0  0  0  0  1  0  0  0  0  1  0
```

Read lane zero on the left. The set bits at positions 3, 9 and 14 form
the mask `0x4208`. The first hit is three bytes into this block, so
[find_comma.nim](../examples/find_comma.nim) returns `16 + 3 = 19`.

For every matching position, use [active packs](../examples/line_breaks.nim).
The last block can be short. Its inactive lanes cannot match, even if you
invert the mask. For quoted fields that cross a chunk boundary, carry quote
and escape state into the next block as in [text_masks.nim](../examples/text_masks.nim).

## Mix two tracks

In [mix_tracks.nim](../examples/mix_tracks.nim), `axpy(mix, voice, 0.5'f32)`
adds each voice sample to the backing track at half gain. On the four-lane
SSE2 path, `MULPS` scales all four voice samples and `ADDPS` adds them to
the backing samples.

| Step | Lane 0 | Lane 1 | Lane 2 | Lane 3 |
| --- | ---: | ---: | ---: | ---: |
| Voice | 0.5 | −1 | 0 | 0.5 |
| Scaled voice | 0.25 | −0.5 | 0 | 0.25 |
| Backing | 0.25 | 0.5 | −0.5 | 0 |
| Mix | 0.5 | 0 | −0.5 | 0.25 |

Both slices must have the same length and either coincide exactly or be
disjoint. If you cannot guarantee that, use `tryAxpy`. It returns `false`
without modifying the destination on failure.

For the energy of the mix, compute the dot product of the mix with itself.
Choose `dotOrdered` for left-to-right float32 rounding, `dotWide` to multiply
and sum in float64, or `dotFast` when reassociation and fused operations are
acceptable. [Compare the rounding](../examples/dot_precision.nim) or
[store four channels as binary16](../examples/half_pixel.nim).

## Choose a backend

Use `nimony c` or `nimony n` with the pinned compiler on Linux x86-64.
Use `nimony c` on Linux arm64 because native builds have known compiler
issues. The [target matrix](https://github.com/gabbhack/simdfony/blob/main/docs/v2-report.md)
covers the optional SVE and RVV builds and the candidate compiler.

Plain `import simdfony` exposes byte and float32 slices and execution policies.
The default policy chooses an implementation for the build, CPU and input
length. Use a `With` operation to set a ceiling such as `max128`. It allows
narrower or scalar paths. Use `reference` for the indexed implementation.

See the [API reference](api.md) for checked loads, masks, half precision,
custom vector types and the opt-in `simdLoop` compiler plugin.
