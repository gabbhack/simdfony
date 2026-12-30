# Simdfony

Simdfony provides portable SIMD kernels for Nimony. `src/simdfony.nim`
exports byte scans, float32 operations and execution policies. Start in
`src/simdfony/packs.nim` for lanes and masks. Follow the operation into
`src/simdfony/private/` for the kernel and backend selection.

Read [CONTRIBUTING.md](CONTRIBUTING.md) for setup, style and checks.
Use `nimony.rev` (PIN) for the supported compiler and `nimony.next.rev`
(NEXT) for lint and compatibility checks. Keep their builds separate.

## Change a kernel

- Compare results with the scalar reference. Cover empty inputs, full
  packs, short tails and relevant overlap or invalid ranges.
- Validate before CPU probing, callbacks or writes, even with
  `-d:noAssertions`. Never access inactive lanes outside the slice.
- Keep pointers, intrinsics, FFI and assembly in
  `src/simdfony/private/trusted/`. Review any audit inventory changes.
- For public changes, update [the API](docs/api.md) and a runnable
  [example](examples/README.md).

## Verify from the repository root

After bootstrap, run the affected test on native and C. For example,

```sh
tools/test.sh --profile PIN --cases tests/byte_scans.nim --suite native n -d:release
tools/test.sh --profile PIN --cases tests/byte_scans.nim --suite gcc c -d:release --cc:gcc
```

Run `tools/test.sh --profile PIN --src src` for the full host suite and
`tools/lint.sh` for formatting and Lengi. Check the [CI targets](.github/workflows/ci.yml)
for any affected architectures. Report the profile, backends, results and
untested targets. Include measurements for performance claims.

## Release

1. Bump `version` in `simdfony.nimble`. Use the final version without `-dev` for a stable release.
2. Verify the merged `main` commit with PIN and NEXT. Run the host suite and lint above, then check the [CI matrix](.github/workflows/ci.yml) for supported targets.
3. Create a new `v<version>` tag on the verified commit, push it and publish a GitHub Release from that tag. Include API changes and compatibility notes. Pages publishes the documentation separately.
