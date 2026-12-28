# Contributing

## Run a change locally

On Linux x86-64, install Git, curl, tar, xz, GCC, Clang and binutils. The bootstrap
script builds the compiler selected by [nimony.rev](nimony.rev) in `.tools/`.

```sh
tools/bootstrap.sh --profile PIN
export PATH="$PWD/.tools/pin/nimony/bin:$PATH"
tools/test.sh --profile PIN --src src
nimony c --path:src -r examples/stereo.nim
```

Add a test for the behavior you change. If a public operation changes, update
the [reference](docs/api.md) and its [example](examples/README.md).
The [site builder](site/README.md) includes every indexed example. Keep the
input, call and expected result in the same file.

## Format and check

Use lowercase filenames with underscores, PascalCase for types and camelCase
for functions and variables. The formatters and Lengi use the compiler from
[nimony.next.rev](nimony.next.rev).

```sh
tools/bootstrap.sh --profile NEXT
tools/bootstrap_lint.sh
tools/lint.sh
```

`tools/lint.sh --format` applies the formatters. `--check-format` shows diffs
without writing. `--lengi` runs the examples and portable test cases with
leak and array-bounds checks. Use C and native tests for intrinsics and
guard pages. The [CI workflow](.github/workflows/ci.yml) lists the tools
and commands for each target.

## Review a kernel

- Check ranges and overlap before CPU dispatch, callbacks and writes.
  Keep the checks active under `-d:noAssertions`. Exercise empty inputs,
  exact-width packs and short tails.
- Keep pointers, intrinsics, FFI and assembly in the
  [trusted modules](src/simdfony/private/trusted/). Run `tools/audit.sh`
  and review changes to the [inventory](tools/audit/baseline.txt).
- Run `tools/imports.sh` and `tools/api.sh` to check imports, exported
  signatures and function purity. Run `tools/allocations.sh` for hot paths.
- Compare the result against the scalar implementation before measuring
  [performance](docs/performance.md). For a compiler-specific failure,
  start with the [standalone reproducers](tests/t0/README.md).
