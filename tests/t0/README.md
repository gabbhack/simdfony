# Nimony compiler checks

Run `tools/regressions.sh --profile PIN` or `tools/regressions.sh --profile NEXT`
with the matching compiler installed. The arm64 cases use `qemu-aarch64`
on Linux x86-64. The runner compares known failures against the expected
diagnostic and reports a different failure separately.

## Native arm64

[arm32literal.nim](arm32literal.nim) broadcasts a float32 literal.
[arm32openarray.nim](arm32openarray.nim) tests a vector loop with a tail.
If the backend materializes the literal as binary64, `dup` reads the low
32 bits and the vector lanes can differ from the scalar tail.
[arm32splat.nim](arm32splat.nim) exercises the pack constructor.

## Native x86-64

[mul3_plain.nim](mul3_plain.nim) multiplies two slices and adds a third.
When the backend reuses the register holding an index for an address, it
can keep the index type and fail at the pointer comparison.
[mul3_simdloop.nim](mul3_simdloop.nim) tests the annotated loop.

## Check a compiler patch

Apply the [arm64 patch](nimony-arm64-vdup.patch) or the
[x86-64 patch](nimony-x64-cmp.patch) to a separate Nimony checkout at
[nimony.next.rev](../../nimony.next.rev). Build Nimony there and set
`NIMONY_PATCH_ARM64` or `NIMONY_PATCH_AMD64` to its executable. Run
`tools/regressions.sh --profile PATCH-arm64` or
`tools/regressions.sh --profile PATCH-amd64` from the Simdfony root.
