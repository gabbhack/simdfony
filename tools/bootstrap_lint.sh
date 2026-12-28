#!/usr/bin/env bash
# Install the linters after tools/bootstrap.sh --profile NEXT on Linux x86-64.
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/paths.sh

nph_version=v0.7.0
nph_sha=1a01337e704e18471cf5d584547ff82ce92cb54df1e44b25c5027c73cc67479f
lengi_rev=85739735433558ffb0032d16b1697a6396992405
next="$PWD/.tools/next/nimony"
if [[ ! -x .tools/nim/bin/nimpretty || ! -x $next/bin/nimony ]] ||
   [[ $(git -C "$next" rev-parse HEAD) != "$(cat nimony.next.rev)" ]]; then
  echo 'Run tools/bootstrap.sh --profile NEXT first.' >&2
  exit 1
fi

v2_temp_dir "$PWD/.tools" lint
curl -fsSL --retry 3 -o "$tmp/nph.tar.gz" \
  "https://github.com/arnetheduck/nph/releases/download/$nph_version/nph-linux_x64.tar.gz"
echo "$nph_sha  $tmp/nph.tar.gz" | sha256sum -c -
tar -xzf "$tmp/nph.tar.gz" -C "$tmp" nph

git init -q "$tmp/lengi"
git -C "$tmp/lengi" fetch --depth 1 https://github.com/MojzisekJan/lengi.git "$lengi_rev"
git -C "$tmp/lengi" checkout -q --detach "$lengi_rev"
"$tmp/lengi/build.sh" "$next"
install -Dm755 -t .tools/lint "$tmp/nph" "$tmp/lengi/bin/lengi"
.tools/lint/nph --version
.tools/lint/lengi --version
