#!/usr/bin/env bash
# Build the toolchain for CI or a clean Linux x86-64 checkout. Does not
# change PATH or install anything outside the directory supplied by the caller.
set -euo pipefail
cd "$(dirname "$0")/.."
rev=$(cat nimony.rev)
[[ $rev =~ ^[0-9a-f]{40}$ && $(uname -sm) == 'Linux x86_64' ]]
root=${1:-$PWD/.tools}
mkdir -p "$root"
cd "$root"
if [[ -e nimony ]]; then echo "Expected a fresh tool directory: $PWD" >&2; exit 1; fi
archive() {
  local name=$1 url=$2 sha=$3
  curl -fsSL --retry 3 -o "$name.tar.xz" "$url"
  echo "$sha  $name.tar.xz" | sha256sum -c -
  mkdir "$name"
  tar -xJf "$name.tar.xz" --strip-components=1 -C "$name"
}
archive nim https://nim-lang.org/download/nim-2.4.4-linux_x64.tar.xz \
  8b6b8f7c633d2dd90051dbf22ab3b7cbac24a59d33dcf9a6426dceac2ac4ecd2
archive zig https://ziglang.org/download/0.14.1/zig-x86_64-linux-0.14.1.tar.xz \
  24aeeec8af16c381934a6cd7d95c807a8cb2cf7df9fa40d359aa884195c4716c
export PATH="$PWD/nim/bin:$PATH"
git init --quiet nimony
cd nimony
git fetch --depth 1 https://github.com/nim-lang/nimony.git "$rev"
git checkout --detach FETCH_HEAD
git submodule update --init --depth 1
nim c -d:release --nimcache:"$PWD/nimcache_static/host/hastur_r" -r src/hastur/hastur.nim build all
bin/nimony --version
