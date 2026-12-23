#!/usr/bin/env bash
# Use only the committed files from the pinned checkout and its submodule.
# Neither the checkout itself nor the default Simdfony toolchain is edited.
set -euo pipefail
cd "$(dirname "$0")/../.."
repo=$PWD
source_dir=$(realpath "${1:-.tools/nimony}")
revision=$(cat nimony.rev)
[[ $(uname -sm) == 'Linux x86_64' && $revision =~ ^[0-9a-f]{40}$ ]]
if [[ -x .tools/nim/bin/nim ]]; then export PATH="$PWD/.tools/nim/bin:$PATH"; fi
command -v nim >/dev/null
mkdir -p build
target=$PWD/build/nimony-arkham
if [[ -e $target ]]; then echo "Expected a fresh compiler directory: $target" >&2; exit 1; fi
mimalloc=$(git -C "$source_dir" rev-parse "$revision:vendor/mimalloc")
git -C "$source_dir/vendor/mimalloc" cat-file -e "$mimalloc^{commit}"
git clone --quiet --no-checkout --no-hardlinks "$source_dir" "$target"
cd "$target"
git checkout --quiet --detach "$revision"
git -C "$source_dir/vendor/mimalloc" archive "$mimalloc" | tar -xf - -C vendor/mimalloc
git apply "$repo/experimental/arkham/bytes.patch"
# These enums and tag IDs are generated, never edited by hand.
nim c --hints:off --nimcache:"$PWD/nimcache_static/host/instructions" -r tools/gen_instructions.nim
nim c -d:release --nimcache:"$PWD/nimcache_static/host/hastur_r" -r src/hastur/hastur.nim build all
bin/nimony --version
echo "Patched compiler: $target/bin/nimony"
