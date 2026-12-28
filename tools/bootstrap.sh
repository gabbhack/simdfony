#!/usr/bin/env bash
# Build the toolchain for CI or a clean Linux x86-64 checkout. Does not
# change PATH or install anything outside the directory supplied by the caller.
#
# Usage:
#   tools/bootstrap.sh [--profile PIN|NEXT|MASTER] [root_dir]
#
# PIN and NEXT share nim/ and zig/ under root_dir (default: $PWD/.tools).
# MASTER uses a separate host Nim for nightly checks. Each profile
# writes <nimony_dir>/.nimony.rev with the verified 40-hex commit SHA.
set -euo pipefail
cd "$(dirname "$0")/.."

profile="PIN"
root=""
upstream=https://github.com/nim-lang/nimony.git

while (( $# > 0 )); do
  case "$1" in
    --profile)
      shift
      [[ $# -gt 0 ]] || { echo "Expected PIN, NEXT or MASTER after --profile" >&2; exit 2; }
      profile="$1"
      ;;
    --profile=*)
      profile="${1#*=}"
      ;;
    -h|--help)
      sed -n '2,10p' "$0"
      exit 0
      ;;
    -*)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
    *)
      [[ -z $root ]] || { echo "Unexpected extra argument: $1" >&2; exit 2; }
      root="$1"
      ;;
  esac
  shift
done

case "$profile" in
  PIN)
    rev="$(tr -d '[:space:]' <nimony.rev)"
    subdir="pin"
    ;;
  NEXT)
    rev="$(tr -d '[:space:]' <nimony.next.rev)"
    subdir="next"
    ;;
  MASTER)
    # Resolve once so the nightly build and its recorded SHA always agree.
    rev="$(git ls-remote --exit-code "$upstream" refs/heads/master | cut -f1)"
    subdir="master"
    ;;
  *)
    echo "Unknown profile: $profile (expected PIN, NEXT or MASTER)" >&2
    exit 2
    ;;
esac

[[ $rev =~ ^[0-9a-f]{40}$ && $(uname -sm) == 'Linux x86_64' ]]
echo "Nimony $profile $rev"

root="${root:-$PWD/.tools}"
mkdir -p "$root"
cd "$root"
root="$PWD"

BOOTSTRAP_TMPDIRS=()
cleanup_bootstrap() {
  local d
  for d in "${BOOTSTRAP_TMPDIRS[@]}"; do
    if [[ -n $d && -d $d ]]; then rm -rf -- "$d"; fi
  done
}
trap cleanup_bootstrap EXIT

archive() {
  local name=$1 url=$2 sha=$3 probe=$4
  if [[ -x "$name/$probe" ]]; then
    echo "Reusing existing $name in $PWD/$name"
    return 0
  fi
  if [[ -e "$name" || -L "$name" ]]; then
    echo "ERROR: Refusing to overwrite existing path $PWD/$name (missing executable $probe)" >&2
    exit 1
  fi
  local tmpdir
  tmpdir="$(mktemp -d "$PWD/.bootstrap-${name}.XXXXXX")"
  BOOTSTRAP_TMPDIRS+=("$tmpdir")
  curl -fsSL --retry 3 -o "$tmpdir/$name.tar.xz" "$url"
  echo "$sha  $tmpdir/$name.tar.xz" | sha256sum -c -
  mkdir "$tmpdir/$name"
  tar -xJf "$tmpdir/$name.tar.xz" --strip-components=1 -C "$tmpdir/$name"
  if [[ ! -x "$tmpdir/$name/$probe" ]]; then
    echo "ERROR: Extracted $name archive is missing executable $probe" >&2
    exit 1
  fi
  mv "$tmpdir/$name" "$PWD/$name"
  rm -rf -- "$tmpdir"
}

if [[ $profile == MASTER ]]; then
  # Upstream BIF needs std/bitops.byteSwap, absent from Nim 2.4.4.
  archive nim-master https://github.com/nim-lang/nightlies/releases/download/2026-12-27-devel-1f8308159bb93edc76ed5665e1ba401bae57c8e6/nim-2.4.5-linux_x64.tar.xz \
    35c4898025d8b02010b659638c180dc72353d295156ff3a423aad2b7bacfb358 bin/nim
  export PATH="$PWD/nim-master/bin:$PATH"
else
  archive nim https://nim-lang.org/download/nim-2.4.4-linux_x64.tar.xz \
    8b6b8f7c633d2dd90051dbf22ab3b7cbac24a59d33dcf9a6426dceac2ac4ecd2 bin/nim
  archive zig https://ziglang.org/download/0.14.1/zig-x86_64-linux-0.14.1.tar.xz \
    24aeeec8af16c381934a6cd7d95c807a8cb2cf7df9fa40d359aa884195c4716c zig
  export PATH="$PWD/nim/bin:$PATH"
fi

target="$PWD/$subdir/nimony"
if [[ -e $target ]]; then
  if [[ -x "$target/bin/nimony" && -f "$target/.nimony.rev" && "$(tr -d '[:space:]' <"$target/.nimony.rev")" == "$rev" ]]; then
    if [[ -f "$target/.nimony.bin.sha256" ]]; then
      if ! (cd "$target" && sha256sum -c .nimony.bin.sha256 >/dev/null 2>&1); then
        echo "ERROR: Existing $target failed .nimony.bin.sha256 binary integrity check" >&2
        exit 1
      fi
    fi
    echo "Reusing bootstrapped $profile Nimony ($rev) in $target"
    if [[ $profile == PIN && ! -e "$root/nimony" && ! -L "$root/nimony" ]]; then
      ln -s "$subdir/nimony" "$root/nimony"
    fi
    exit 0
  fi
  echo "Expected a fresh tool directory: $target" >&2
  exit 1
fi

mkdir -p "$PWD/$subdir"
git init --quiet "$target"
cd "$target"
git fetch --depth 1 "$upstream" "$rev"
git checkout --detach FETCH_HEAD
actual="$(git rev-parse HEAD)"
if [[ $actual != "$rev" ]]; then
  echo "Bootstrap SHA mismatch: got $actual, expected $rev" >&2
  exit 1
fi
git submodule update --init --depth 1
nim c -d:release --nimcache:"$PWD/nimcache_static/host/hastur_r" -r src/hastur/hastur.nim build all
printf '%s\n' "$rev" > "$PWD/.nimony.rev"
sha256sum bin/nimony bin/arkham bin/shoggoth bin/nifasm bin/nimsem > "$PWD/.nimony.bin.sha256"

if [[ $profile == PIN && ! -e "$root/nimony" && ! -L "$root/nimony" ]]; then
  ln -s "$subdir/nimony" "$root/nimony"
fi

echo "Bootstrapped $profile Nimony ($rev) at $target/bin/nimony"
bin/nimony --version
