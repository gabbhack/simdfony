# Simdfony examples

From the repository root, use the [pinned Nimony compiler](../nimony.rev)
to run any file in this directory. Each program checks its own result.

```sh
nimony c --path:src -r examples/find_comma.nim
```

The program prints `19`, the byte offset of the first comma. On Linux x86-64,
replace `c` with `n` to try the native backend.

## Text and buffers

| Program | What to look for |
| --- | --- |
| [compact_name.nim](compact_name.nim) | Remove the dots from `S.i..m.d.f.o.n.y` and print the eight remaining letters. |
| [compress_mask.nim](compress_mask.nim) | Switch between two messages with a 16-bit mask and check the zero-filled tail. |
| [find_comma.nim](find_comma.nim) | Limit execution to 128 bits and resume the search after a match. |
| [strip_cr.nim](strip_cr.nim) | Remove carriage returns in place and pass just the retained bytes to the next operation. |
| [line_breaks.nim](line_breaks.nim) | Convert matching lanes into byte offsets, including those in the last partial block. |
| [text_scan.nim](text_scan.nim) | Scan a number, stop at a quote and classify several byte classes in one pass. |
| [text_masks.nim](text_masks.nim) | Carry quote state across chunks so a comma inside a string stays part of that string. |

## Floating point

| Program | What to look for |
| --- | --- |
| [mix_tracks.nim](mix_tracks.nim) | Mix two tracks at half gain and reject a short input without writing. |
| [dot_precision.nim](dot_precision.nim) | See why the same three products sum to zero in float32 and one in float64. |
| [half_pixel.nim](half_pixel.nim) | Pack four color channels into eight bytes and recover them as float32. |

For a separate project, install Simdfony with Pnak as shown in the
[README](../README.md), copy one file into the project and run
`nimony c -r find_comma.nim` without `--path:src`.
