# Safety boundary

Use `openArray`, `array[N,T]`, `Pack` and `Mask` in new algorithms. Keep direct
pointer operations, bit casts, FFI and instruction declarations in
[`private/trusted`](../src/simdfony/private/trusted/). The directory is a review
boundary, not a sandbox: internal modules are not supported public entry points.

* `storage.nim` only transfers numeric lanes. Width comes from the fixed array;
  equal byte sizes are required for reinterpretation. Validate `0 <= i` and
  `i <= len - N` **before** indexing, not `i + N <= len`. Snapshot one side
  of each copy so `copyMem` gets disjoint storage, even for aliased inputs.
* `bytes.nim` and `halfblocks.nim` hide pointer/count calls behind equal-sized
  arrays. FP16 operations take an enum and check the returned prefix before
  processing the rest. The C code must still respect its write bounds.
* `bits.nim` handles representation changes; `bitcount.nim` handles zero before
  `ctz`/`clz`. Native SWAR loads are for the supported little-endian native
  targets only. Do not copy their unaligned typed reads into the C backend.
* `selection.nim` caps a request at the detected host level. Its postcondition
  proves the minimum of the two inputs, **not** CPU detection. `x86calls.nim`
  is included by the dispatcher; only invoke its target-specific helpers from
  the gated branches. Scalable loops validate progress before taking an address.
  The plugin, generated code, native register rules and C headers still require
  hardware, guard-page and assembly tests.

## Reviewing a change

Run from the repository root with the pinned compiler. `tools/ci.sh` runs all
three checks below. For a nonstandard installation set `NIMONY_ROOT` to the
compiler checkout containing `bin/nifler` and `src/lib/nifreader.nim`.

```sh
tools/audit.sh
tools/language-lint.sh
tools/test.sh quick n -d:release
```

`tools/audit.sh` parses the unexpanded NIF of `src` before conditional branches
are discarded. It watches a [list of tokens](../tools/audit/audit.nim) including
style variants, not comments or strings. Outside `trusted`, `src` may contain
only regular `.nim` files with no watched operations. Everything else, including
symlinks, is inventoried by path as `foreign` regardless of extension. Inside
`trusted`, compare `tools/audit.sh --list` with the [reviewed inventory](../tools/audit/baseline.txt);
justify any count or file changes in review. Do not refresh it blindly. This is a syntactic check,
not analysis of aliases, generated code, C contents or substitutions that leave
counts unchanged.

`tools/test.sh` runs positive clients including a backend with forbidden copies
and client overloads marked `{.error.}`. `tools/language-lint.sh` builds negative
controls all the way through `nimony n` and `nimony c`: `check` alone misses
hook insertion on the pinned version. The strict bounds client uses
`staticContracts` locally; that feature is **not** required in user modules.
Dynamic failures for full loads and stores are checked with `-d:noAssertions`.
The checks do not certify arbitrary unchecked builds or prove zero allocations
or zero machine-level copies. See [API preconditions](api.md) for user code.

### Internal integer loops

Use `laneIndices(first, limit)` from `simdfony/private/lanes` for index loops
in generic code. On the pinned compiler the generic `..<` iterator can bind
its integer comparison in the client module, silently skipping reads or
writes. The concrete iterator keeps the half-open range postcondition while
binding its comparison in the library. `tests/indexBindings.nim` exercises
this with a caller-defined `<`.

### Backend authors and value iteration

All five generic kernels check `lanes(V) > 0` before entering the loop. Build
with `-d:simdfonyCheckBackend` to additionally check the range of `firstTrue`
(-1 or a lane index) and `countTrue` (0 through width) per block. These checks
cannot establish whether a backend actually loads or stores the right data.
`tools/imports.sh` checks qualified types in both orders of each public
facade/vectors/blocks/dispatch pair.

### Compatibility and allocation checks

`tools/api.sh` compares the default `nimony check` interface against
`tools/audit/api.txt`. The NIF reader keeps the declaring module, declaration
kind, type variables, parameters, passing modes, return types and type shapes.
It reads resolved `export`, `fromexport` and `exportexcept` edges from the
compiler's semantic indices, using paths relative to `src` and sorted name
lists. The inventory includes global and thread-local bindings, private
concepts in public modules (including inherited requirements), and the three
selection declarations exposed by dispatch. A compiled fixture checks the
reader against conditional exclusions, concept inheritance and globals.
The full diff is advisory (also printed in the Actions summary); changing
private representation does not require updating the snapshot. `--strict`
opts into exact matching and `--list` prints a new inventory. The mandatory
policy rejects unexpected private re-exports and new `proc` overloads under
names recorded as `func`. It compares the module, name and normalized generic
and parameter signature (not parameter names or result types). Removing one
`proc` cannot hide the weakening of a different overload. Type, borrowing, allocation and
negative compilation checks run independently. Recheck after compiler upgrades:
concrete generic instantiation keys are compiler-specific. This inventory isn't
an ABI or source compatibility proof: it ignores routine bodies and pragmas,
normalizes symbol suffixes and does not enumerate every conditional build.

`tools/allocations.sh` tests representative hot paths on Linux C builds with
GCC and Clang, `-d:useMimalloc` and GNU linker wrapping of malloc, calloc and
realloc (libc and mi_ variants). A real `newSeq` must increment the counter.
This counts calls, not net live bytes. It does not instrument the default
region allocator, native code, library-internal calls or every execution path.

### Compaction feature gates

`compress` retains its portable stable, zero-filling semantics. Hardware
selection is internal to the trusted C path, independent of the public
fixed-width *kernel* ceiling. `CpuFeatures` describes usable instruction
bundles, not just CPU advertising. The existing OSXSAVE/XCR0, POPCNT and FMA
requirements still apply. In particular AVX-512BW does **not** imply VBMI2.

* x86 byte groups of 32, 48 or 64 lanes can use SSSE3 or AVX2 shuffles.
  A single 16-byte pack keeps the portable loop: the SSSE3 call and shuffle
  setup regressed default-width filtering on Clang. Full 512-bit inputs can use
  `vpcompressb/w` with VBMI2 or `vpcompressd/q` with the wide target bundle.
* Little-endian AArch64 with NEON uses `tbl`. Without NEON or on big-endian
  AArch64 the fixed-width helper uses address-order scalar compaction instead.
  Scalable builds check SVE at runtime
  before widening bytes to words for `compact`. RISC-V scalable builds already
  require V; `vcompress.vm` stores only the active prefix for each dynamic VL.
* Other shapes, native and `-d:simdfonyScalar` retain the scalar reference.
  The adapter restricts shapes and sizes at instantiation. Suffixes are
  initialized independently of the hardware's inactive-lane policy.

`tools/compaction.sh` checks x86 lowering, host results and baseline musl
execution on older virtual CPUs. `tools/scalable.sh` covers additional VLs.
These are correctness and instruction checks, not throughput guarantees.

The same script feeds synthetic CPUID leaves and XCR0 values to the production
decoder, distinguishing AVX-512BW and VBMI from VBMI2 and checking that
unavailable OS register state limits the usable features.
For AVX-512BW without VBMI2, `tools/compaction.sh` also compiles a test-only
CPU profile with marker writes in place of hardware calls. This exercises the
actual Nimony dispatch for all four lane sizes on a baseline machine. It
complements (but does not replace) hardware runs and instruction checks.

### Filtering versus compaction

`Pack` describes a logical value, not a physical register or an execution
policy. `private/trusted/capabilities` reads the existing OS-gated decoder;
`private/policy` maps features to fixed-width targets and chooses a byte
filter separately. The public `SimdLevel` is a ceiling for explicit kernels,
not permission to execute VBMI2. Scalable availability is checked independently.

Default `removeByte` selects once per span. On x86-64 C, a full block and
usable VBMI2 allow register compression and an ordinary 64-byte store. At
entry to each iteration, written <= read; after loading the entire block,
written + 64 <= read + 64 <= length. Thus no unread input is overwritten.
The discarded suffix is unspecified. A short span or missing capability
selects a simple Nimony loop. Explicit `U8x64` can also use this kernel.
General predicates and partition use an exact-prefix `compressStore` instead:
empty masks do nothing and full masks store directly. `compress` itself still
returns a zero-padded value and can dispatch independently per value.

`tools/compaction.sh` additionally traces the actual shuffle instruction PCs
in a single-shape `U8x64` probe, with positive and negative checks on four
virtual CPUs. The probe never infers execution from CPUID output alone.
The synthetic x86 client also counts calls to the feature reader and the
whole-span filter: zero of either below 64 bytes, one query and at most one
kernel entry even for 1025 bytes. This checks dispatch, not ISA execution.


### Generated byte filters

`experimental.simdFilter` is narrower than a pack callback. `expandfilter`
accepts one item, one unsigned comparison and one immutable byte operand;
the operand is either a parameter or a `u8` literal. It checks the built-in
types in the client. The plugin emits a comparison tag at compile time, not
a call to `keep` or an overloaded client operator. The predicate cannot
observe writes to the span. Only the returned prefix is meaningful.

The wrapper applies the same whole-span policy as `removeByte` but does
not call that implementation. The specialized Nimony loop binds its address
arithmetic inside `private/trusted/predicates`. Only complete blocks form
addresses. The iterator advances `written` by the population of a 64-bit
mask, preserving `written <= read`. This permits the same full store proof
as above, including the last mixed block. The scalar path loads one byte
and writes it only if selected. Its `requires` checks the initial cursor
order, and its loop invariant proves `0 <= written <= read <= len` is
preserved. Neither unchecked indexing nor a pointer is needed there.
No register or pointer is exposed in the generated function signature.

`tools/predicates.sh` compiles a test-only register model, including a
counter for comparisons, so bypassing a supported leaf is observable on a
baseline runner. It checks zero feature queries below 64 bytes, otherwise
one, and exactly `len div 64` vector comparisons when enabled. The model
is not hardware execution. Separately the script checks GCC/Clang machine
code and runs the real binary on older CPU models under QEMU.

### Generated loop inputs

`loopvalidate` accepts only same-index reads and a single same-index write.
`loopplan` estimates native register pressure on the validated expression,
but the **client** selects the plan, not the machine running the plugin.
`loopgen` binds the operations for each lowering. `checkLoopInput` runs on
every input in the entry wrapper, before dispatch and before any write.
For equal nonempty spans identical start addresses are allowed. Otherwise
the unsigned distance between start addresses divided by the element size
must be at least the common element count.
The check never computes an end address or takes an address for an empty span.
Read-only inputs need not be mutually disjoint. Each block consumes all its
inputs before the store; the fixed tail uses bounded loads/stores and the
scalable version advances by the hardware's actual active count.
