<h1 align="center">
  <img src="assets/logo.svg" width="96" height="96" alt=""><br>
  Simdfony
</h1>
<p align="center">Portable SIMD for Nimony. Scan text, filter bytes and compute on floating-point slices.</p>
<p align="center">
  <a href="#install">Install</a> ·
  <a href="https://gabbhack.github.io/simdfony/">Interactive demo</a> ·
  <a href="docs/guide.md">Guide</a> ·
  <a href="examples/README.md">Examples</a> ·
  <a href="docs/api.md">API reference</a> ·
  <a href="docs/v2-report.md">Benchmarks and targets</a>
</p>

## Two messages in 16 bytes

[![A mask selects the eight letters in S2i02m6d1f2o2n8y to spell Simdfony](assets/lanes.svg)](https://gabbhack.github.io/simdfony/)

Choose one bit per byte. `compress` collects the selected bytes in order
and fills the remaining lanes with zeros.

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

This prints `Simdfony`. Change `0xAAA5` to `0x555A` and it prints `20261228`.
[Try a different mask](https://gabbhack.github.io/simdfony/) and download
the resulting Nimony program.

## Install

Use [Nimony (Nim 3)](https://github.com/nim-lang/nimony) and Pnak from the
[same compiler revision](nimony.rev). Nim 2 cannot compile this library.
Run these commands in an empty project directory.

```sh
echo 'requires "https://github.com/gabbhack/simdfony"' >> app.nimble
pnak fetch
```

Save the program above as `message.nim` and run `nimony c -r message.nim`.
In an existing project, add the requirement to its own `.nimble` file.

<details>
<summary>Build the pinned compiler and run the examples on Linux x86-64</summary>

Install Git, curl, tar, xz and a C toolchain first.

```sh
git clone https://github.com/gabbhack/simdfony.git
cd simdfony
tools/bootstrap.sh --profile PIN
export PATH="$PWD/.tools/pin/nimony/bin:$PATH"
nimony c --path:src -r examples/compress_mask.nim
nimony n --path:src -r examples/compress_mask.nim
```

The first build downloads the compiler sources and build tools into
`.tools/`. Use the export line again in a new shell from the repository root.

</details>

## Choose an operation

| Task | Start with | Example |
| --- | --- | --- |
| Find a delimiter and resume at the next byte | `findByte`, `findAnyByte` | [Scan a row](examples/find_comma.nim) |
| Remove bytes without allocating a second buffer | `removeByte`, `keepBytes` | [Strip carriage returns](examples/strip_cr.nim) |
| Collect every matching position, including the last partial block | `activePacks`, `trueLanes` | [Locate line breaks](examples/line_breaks.nim) |
| Ignore punctuation inside quoted text across chunk boundaries | `oddRunFollowers`, `prefixXor` | [Carry a mask across chunks](examples/text_masks.nim) |
| Add a voice track at half gain | `axpy`, `tryAxpy` | [Mix two tracks](examples/mix_tracks.nim) |
| Control rounding in a dot product | `dotFast`, `dotOrdered`, `dotWide` | [Compare sums](examples/dot_precision.nim) |
| Store four float32 channels in eight bytes | `toHalfBitsInto`, `fromHalfBitsInto` | [Encode an RGBA pixel](examples/half_pixel.nim) |

## How execution works

`import simdfony` gives you byte operations, float32 kernels and execution
policies. Slice operations select an implementation for the build, CPU and
input length. A short scan can finish before the first vector load.
Use `findByteWith(max128, row, 0, byte(','))` to cap the vector width or
`findByteWith(reference, row, 0, byte(','))` for the scalar reference.

For explicit lane operations, import `simdfony/packs` and `simdfony/blocks`.
A `U8x16` always contains 16 bytes, regardless of the host register width.
Binary16 operations live in `simdfony/half`. Custom vector types use
`simdfony/fixed`. Only annotated loops need the `simdfony/loops` plugin.

Use the C backend on Linux arm64. For x86-64, arm64 and RISC-V support,
compiler limitations and migration notes, see the
[verification report](docs/v2-report.md).

[API contracts](docs/api.md) · [Safety](docs/safety.md) ·
[Tests and benchmarks](docs/validation.md) · [Architecture (RU)](docs/architecture-v2.ru.md) ·
[MIT license](LICENSE)
