# Opt-in byte SIMD for native amd64

This experiment is **not** required for regular Simdfony builds. The patch is
for the Nimony revision in [`nimony.rev`](../../nimony.rev) only. It adds
three register-only operations to the intrinsic table, Arkham x64 lowering
and Nifasm encoder, without exposing registers in public signatures:

| Operation | Role |
| --- | --- |
| `pcmpeqb` | 16 parallel byte equality tests |
| `pmaxub` | unsigned `a >= b` via `max(a,b) == a` |
| `pmovmskb` | bit *i* from the sign bit of byte *i*; used directly for ASCII |

The native code processes complete unaligned 16-byte blocks followed by a
bounded scalar tail. Comparisons on 8–15 lanes continue to use SWAR. All
registers stay inside a single function; `Float128` is an opaque carrier,
not floating-point arithmetic. There is no `POPCNT` requirement for masks or
the byte kernels. This is not a guarantee about arbitrary code emitted by
Arkham, including its math-library lowering.

## Reproduce from the repository root (Linux x86-64)

```sh
# Requires Git, tar, curl, a host C toolchain, binutils and qemu-x86_64.
tools/bootstrap.sh                 # skip if .tools is already populated
experimental/arkham/build.sh
export NIMONY="$PWD/build/nimony-arkham/bin/nimony"
experimental/arkham/check.sh
"$NIMONY" n -d:release -d:simdfonyArkhamSse2 --path:src \
  --nimcache:build/sse-demo.cache -o:./build/sse-demo -r examples/search.nim
```

Alternatively pass an existing pinned Git checkout with its `vendor/mimalloc`
submodule to `build.sh /path/to/nimony` and supply Nim 2.4.4 on `PATH`.
The script creates a fresh checkout under `build/`, applies `bytes.patch`,
regenerates tags and builds the compiler there. It never writes to the source
checkout. It refuses to overwrite an existing `build/nimony-arkham` directory.
Do not share a `--nimcache` between stock and patched compilers or build modes.

The checks run both debug and release, compare all pairs of byte values,
exercise lengths and offsets, repeat comparisons and kernels on emulated Core 2,
and inspect the named functions in the release binary with `objdump`.
For a machine-specific comparison, compile the same workload with both modes:

```sh
for mode in swar sse; do
  flag=''
  if [ "$mode" = sse ]; then flag=-d:simdfonyArkhamSse2; fi
  echo "$mode"
  "$NIMONY" n -d:release $flag --path:src --nimcache:build/bench-$mode.cache \
    -o:./build/bench-$mode -r bench/search.nim
done
```
