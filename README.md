# Simdfony

Portable, type-checked SIMD for **Nimony** (Nim 3). Fixed logical vectors,
opaque masks and specialized kernels over `openArray`, without heap allocation.
This is a development library; it does not target the Nim 2 compiler.

## Use

Install Nimony at the commit in `nimony.rev` (see its [build instructions](https://github.com/nim-lang/nimony)).
Clone this repo and pass `--path:/path/to/simdfony/src` to `nimony`.
The Nimble manifest describes the layout; build with `nimony`, not `nim`.

```nim
import simdfony, std/syncio

let data = [1'u8, 2'u8, 3'u8]
echo findByte(data, 2'u8)          # 1
let v = loadPart(U8s, data, 0)
let active = firstN(U8s, v.count)
echo countTrue(eq(v.value, zero(U8s)) and active)  # 0
```

```sh
mkdir -p build
nimony c --path:src -d:release -o:./build/search examples/search.nim
./build/search
tools/test.sh                          # native, GCC, Clang and rejection tests
tools/test.sh fast n -d:release        # one configuration (name, backend, flags)
```

- [API and numerical contracts](docs/api.md)
- [Example: bounded CR/LF search](examples/search.nim)
- [Five reusable kernels](src/simdfony/kernels.nim) and [structural concepts](src/simdfony/concepts.nim)

Generated Nimony sources are checked in. Run `python3 tools/generate.py` after
changing the operation table. Python is not a dependency of client programs.
