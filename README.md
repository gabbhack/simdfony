<h1 align="center">
  <img src="assets/logo.svg" width="116" height="116" alt="Violin with four strings"><br>
  Simdfony
</h1>

<p align="center">Portable SIMD for Nimony. Mix audio, rearrange pixels and scan text a block at a time.</p>
<p align="center">
  <a href="#install">Install</a> ·
  <a href="docs/guide.md">Guide</a> ·
  <a href="examples/README.md">Examples</a> ·
  <a href="https://gabbhack.github.io/simdfony/">Interactive demo</a> ·
  <a href="docs/api.md">API reference</a>
</p>

## Swap stereo channels

A stereo buffer alternates left and right samples. Read four frames into
two packs, then write the channels back in reverse order.

[![Each pair of samples changes from left, right to right, left](assets/stereo.svg)](examples/stereo.nim)

```nim
import std/syncio
import simdfony/packs

let frames = [1'f32, 0, 0.5, -0.5, 0, -1, 0.25, -0.25]
let (left, right) = F32x4.loadInterleaved(frames, 0)

var swapped: array[8, float32]
swapped.storeInterleaved(0, right, left)
echo swapped[0], ", ", swapped[1]
```

The first frame goes from `1.0, 0.0` to `0.0, 1.0`.
[Check all four frames](examples/stereo.nim) or [mix two tracks](examples/mix_tracks.nim).

## Install

Use [Nimony](https://github.com/nim-lang/nimony) and Pnak from the
[recommended revision](nimony.rev). In an empty directory, run

```sh
echo 'requires "https://github.com/gabbhack/simdfony"' >> app.nimble
pnak fetch
```

Save the example as `stereo.nim` and run `nimony c -r stereo.nim`.
The [installation guide](docs/guide.md#install) covers building Nimony
and adding Simdfony to an existing project.

## What do you want to do?

| Task | Start with | Try it |
| --- | --- | --- |
| Mix sound | `axpy`, `tryAxpyWithin` | [Add an echo](examples/echo_buffer.nim) |
| Rearrange color channels | `swizzle` | [Convert RGBA to BGRA](examples/swap_rb.nim) |
| Find a delimiter | `findByte`, `findAnyByte` | [Read a header](examples/header_value.nim) |
| Filter a buffer in place | `removeByte`, `keepBlocks` | [Keep phone digits](examples/keep_digits.nim) |
| Interpret a bit mask | `compress`, `expand` | [Read two messages](examples/compress_mask.nim) · [Build a drum pattern](examples/drum_pattern.nim) |
| Control rounding | `dotOrdered`, `dotWide` | [Compare sums](examples/dot_precision.nim) |
| Vectorize a loop | `simdLoop` | [Fade out a track](examples/fade_out.nim) |

Use `import simdfony` for operations on whole strings and slices. The library
chooses a path based on the build, CPU and input length. Import
`simdfony/packs` for individual lanes or add `simdfony/blocks` to handle
a short final block automatically.

[All examples](examples/README.md) · [Platforms and benchmarks](docs/performance.md) ·
[Contributing](CONTRIBUTING.md) · [MIT license](LICENSE)
