#!/usr/bin/env bash
# Shared V2 toolchain profiles, reproducible tool discovery, strict SHA
# verification, and isolated cache keys (§3.0, §10.2).
# Source this file from tools/*.sh; do not execute directly.
#
# Profiles (§3.0 of docs/architecture-v2.ru.md):
#   PIN         nimony.rev      (--cpu:x86v3, no --fullCheck)
#   NEXT        nimony.next.rev (--cpu:amd64 --cpuExtension:x86v3, --fullCheck)
#   PATCH-arm64 NEXT + docs/nimony-arm64-vdup.patch (isolated cache w/ patch hash)
#   PATCH-amd64 NEXT + docs/nimony-x64-cmp.patch    (isolated cache w/ patch hash)
#
# Never selects profiles from `nimony --version` (both PIN and NEXT report 0.6.5).
# Never requires or enables `-d:simdfonyArkhamSse2` on NEXT.
# Never hardcodes machine-specific /tmp paths; resolves strictly from explicit
# env vars, repo-local .tools/{pin,next}, or PATH.

V2_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

v2_read_rev_file() {
  local path=$1 sha=""
  if [[ -f $path ]]; then
    sha="$(tr -d '[:space:]' <"$path")"
  fi
  if [[ ! $sha =~ ^[0-9a-f]{40}$ ]]; then
    echo "ERROR: Invalid or missing 40-hex revision file: $path" >&2
    return 1
  fi
  printf '%s\n' "$sha"
}

V2_PIN_SHA="$(v2_read_rev_file "$V2_REPO_ROOT/nimony.rev")"
V2_NEXT_SHA="$(v2_read_rev_file "$V2_REPO_ROOT/nimony.next.rev")"

# Build & cache root: strictly isolated under build/v2-ci/
V2_BUILD_ROOT="${V2_BUILD_ROOT:-$V2_REPO_ROOT/build/v2-ci}"

# Library source root: honors SRC_DIR, then SIMDFONY_SRC, defaulting to src.
SIMDFONY_SRC="${SRC_DIR:-${SIMDFONY_SRC:-src}}"

# Resolve a source-tree path cleanly whether absolute or relative (never prefixing
# absolute paths with $V2_REPO_ROOT/).
v2_resolve_src_path() {
  local p=$1 base=${2:-$V2_REPO_ROOT}
  if [[ $p == /* ]]; then
    printf '%s\n' "$p"
  elif [[ -n $base && $base != "$V2_REPO_ROOT" && -e "$base/$p" ]]; then
    (cd "$base" && realpath "$p" 2>/dev/null) || printf '%s/%s\n' "$base" "$p"
  else
    printf '%s/%s\n' "$V2_REPO_ROOT" "$p"
  fi
}

# Normalize a caller-provided SRC_DIR / --src path against the caller's original cwd.
# Preserves relative paths from repo root, keeps absolute paths untouched, and
# resolves relative paths from another cwd to an absolute path.
v2_normalize_src_arg() {
  local p=$1 orig_pwd=${2:-$V2_REPO_ROOT}
  if [[ $p == /* ]]; then
    printf '%s\n' "$p"
  elif [[ -n $orig_pwd && $orig_pwd != "$V2_REPO_ROOT" && -e "$orig_pwd/$p" ]]; then
    (cd "$orig_pwd" && realpath "$p" 2>/dev/null) || printf '%s/%s\n' "$orig_pwd" "$p"
  else
    printf '%s\n' "$p"
  fi
}

# Discover executable tools strictly from explicit env vars, repo-local .tools/, or PATH.
v2_find_first_exec() {
  local cand
  for cand in "$@"; do
    if [[ -n $cand && -x $cand ]]; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  return 1
}

# Resolve the exact 40-hex commit SHA for a Nimony binary from ALL available
# revision sources across both the symlink path and the resolved realpath:
#   1. git -C <real_root> rev-parse HEAD
#   2. git -C <link_root> rev-parse HEAD
#   3. <real_root>/.nimony.rev
#   4. <link_root>/.nimony.rev
# If two or more sources exist and ANY two disagree (or a .nimony.rev file is
# malformed), prints "CONFLICT:<details>" so callers fail loudly and NEVER
# allow a stale/spoofed .nimony.rev beside a symlink to mask the real target's SHA.
v2_nimony_rev() {
  local bin=$1
  [[ -n $bin && -x $bin ]] || return 0

  local link_root real_bin real_root
  link_root="$(cd "$(dirname "$bin")/.." 2>/dev/null && pwd || true)"
  real_bin="$(realpath "$bin" 2>/dev/null || printf '%s' "$bin")"
  real_root="$(cd "$(dirname "$real_bin")/.." 2>/dev/null && pwd || true)"

  local found_sha="" found_src="" conflicts=""
  local -a checks=()
  if [[ -n $real_root ]]; then
    checks+=("real_git:$real_root" "real_rev:$real_root")
  fi
  if [[ -n $link_root && $link_root != "$real_root" ]]; then
    checks+=("link_git:$link_root" "link_rev:$link_root")
  fi

  local item kind root sha
  for item in "${checks[@]}"; do
    kind="${item%%:*}"
    root="${item#*:}"
    sha=""
    case "$kind" in
      *_git)
        if [[ -e "$root/.git" ]]; then
          sha="$(git -C "$root" rev-parse HEAD 2>/dev/null || true)"
          [[ $sha =~ ^[0-9a-f]{40}$ ]] || sha=""
        fi
        ;;
      *_rev)
        if [[ -f "$root/.nimony.rev" ]]; then
          sha="$(tr -d '[:space:]' <"$root/.nimony.rev")"
          if [[ ! $sha =~ ^[0-9a-f]{40}$ ]]; then
            conflicts+="${conflicts:+,}${kind}=invalid"
            continue
          fi
        fi
        ;;
    esac
    [[ -n $sha ]] || continue
    if [[ -z $found_sha ]]; then
      found_sha="$sha"
      found_src="$kind"
    elif [[ $sha != "$found_sha" ]]; then
      conflicts+="${conflicts:+,}${found_src}=${found_sha}!=${kind}=${sha}"
    fi
  done

  if [[ -n $conflicts ]]; then
    printf 'CONFLICT:%s\n' "$conflicts"
    return 0
  fi
  if [[ -n $found_sha ]]; then
    printf '%s\n' "$found_sha"
  fi
}

v2_discover_tools() {
  local path_nimony=""
  path_nimony="$(command -v nimony 2>/dev/null || true)"

  if [[ -z ${NIMONY_PIN:-} ]]; then
    NIMONY_PIN="$(v2_find_first_exec \
      "$V2_REPO_ROOT/.tools/pin/nimony/bin/nimony" || true)"
    # Only auto-select from generic .tools/nimony, NIMONY, or PATH if the binary's
    # verified revision actually matches nimony.rev (never mistake NEXT on PATH for PIN!).
    if [[ -z $NIMONY_PIN ]]; then
      local cand cand_sha
      for cand in "$V2_REPO_ROOT/.tools/nimony/bin/nimony" "${NIMONY:-}" "$path_nimony"; do
        [[ -n $cand && -x $cand ]] || continue
        cand_sha="$(v2_nimony_rev "$cand")"
        if [[ $cand_sha == "$V2_PIN_SHA" ]]; then
          NIMONY_PIN="$cand"
          break
        fi
      done
    fi
  fi

  if [[ -z ${NIMONY_NEXT:-} ]]; then
    NIMONY_NEXT="$(v2_find_first_exec \
      "$V2_REPO_ROOT/.tools/next/nimony/bin/nimony" || true)"
    # Only auto-select from generic .tools/nimony, NIMONY, or PATH if the binary's
    # verified revision actually matches nimony.next.rev.
    if [[ -z $NIMONY_NEXT ]]; then
      local cand cand_sha
      for cand in "$V2_REPO_ROOT/.tools/nimony/bin/nimony" "${NIMONY:-}" "$path_nimony"; do
        [[ -n $cand && -x $cand ]] || continue
        cand_sha="$(v2_nimony_rev "$cand")"
        if [[ $cand_sha == "$V2_NEXT_SHA" ]]; then
          NIMONY_NEXT="$cand"
          break
        fi
      done
    fi
  fi

  # Optional patched NEXT binaries (never fall back to stock NEXT!).
  NIMONY_PATCH_ARM64="${NIMONY_PATCH_ARM64:-}"
  NIMONY_PATCH_AMD64="${NIMONY_PATCH_AMD64:-}"

  if [[ -z ${ZIG:-} ]]; then
    ZIG="$(v2_find_first_exec \
      "$V2_REPO_ROOT/.tools/zig/zig" \
      "$(command -v zig 2>/dev/null || true)" || true)"
  fi

  if [[ -n ${QEMU_X86_64+x} ]]; then
    QEMU_X86="$QEMU_X86_64"
  elif [[ -z ${QEMU_X86+x} ]]; then
    QEMU_X86="$(v2_find_first_exec \
      "$(command -v qemu-x86_64 2>/dev/null || true)" || true)"
  fi
  if [[ -z ${QEMU_ARM:-} ]]; then
    QEMU_ARM="$(v2_find_first_exec \
      "$(command -v qemu-aarch64 2>/dev/null || true)" || true)"
  fi
  if [[ -z ${QEMU_RV:-} ]]; then
    QEMU_RV="$(v2_find_first_exec \
      "$(command -v qemu-riscv64 2>/dev/null || true)" || true)"
  fi

  GCC="${GCC:-$(command -v gcc 2>/dev/null || true)}"
  CLANG="${CLANG:-$(command -v clang 2>/dev/null || true)}"
  LLVM_OBJDUMP="${LLVM_OBJDUMP:-$(command -v llvm-objdump 2>/dev/null || true)}"
}

v2_hash_text() {
  printf '%s' "$1" | sha256sum | cut -c1-12
}

v2_file_hash() {
  if [[ -f $1 ]]; then
    sha256sum "$1" | cut -c1-12
  else
    printf 'none'
  fi
}

v2_full_file_hash() {
  local target=$1
  if [[ -e $target ]]; then
    local resolved
    resolved="$(realpath "$target" 2>/dev/null || printf '%s' "$target")"
    if [[ -f $resolved ]]; then
      sha256sum "$resolved" | cut -d' ' -f1
      return 0
    fi
  fi
  printf 'missing'
}

v2_headers_hash() {
  local src_dir=$1 resolved trusted
  resolved="$(v2_resolve_src_path "$src_dir")"
  trusted="$resolved/simdfony/private/trusted"
  if [[ -d $trusted ]]; then
    local -a hdrs=()
    mapfile -t hdrs < <(find "$trusted" -maxdepth 2 -name '*.h' -type f 2>/dev/null | LC_ALL=C sort)
    if (( ${#hdrs[@]} > 0 )); then
      sha256sum "${hdrs[@]}" | sha256sum | cut -c1-10
      return 0
    fi
  fi
  printf 'nohdr'
}

v2_src_uses_v2_layout() {
  local src_dir=$1 resolved
  resolved="$(v2_resolve_src_path "$src_dir")"
  [[ -f "$resolved/simdfony/execution.nim" ||
     -f "$resolved/simdfony/packs.nim" ||
     -f "$resolved/simdfony/loops.nim" ||
     "$src_dir" == "src-v2" ]]
}

v2_host_supports_v3() {
  [[ $(uname -m) == x86_64 && -r /proc/cpuinfo ]] || return 1
  local flags
  flags="$(grep -m1 '^flags' /proc/cpuinfo || true)"
  local req
  for req in avx2 bmi1 bmi2 f16c fma movbe popcnt sse4_2; do
    [[ " $flags " == *" $req "* ]] || return 1
  done
  return 0
}

# Verify .nimony.bin.sha256 (if present beside the binary's checkout root)
# to detect stale or tampered bin/ artifacts after a git checkout without rebuild.
v2_verify_bin_sha256() {
  local bin=$1 profile=$2
  local link_root real_bin real_root root
  link_root="$(cd "$(dirname "$bin")/.." 2>/dev/null && pwd || true)"
  real_bin="$(realpath "$bin" 2>/dev/null || printf '%s' "$bin")"
  real_root="$(cd "$(dirname "$real_bin")/.." 2>/dev/null && pwd || true)"

  for root in "$real_root" "$link_root"; do
    [[ -n $root && -f "$root/.nimony.bin.sha256" ]] || continue
    if ! (cd "$root" && sha256sum -c .nimony.bin.sha256 >/dev/null 2>&1); then
      echo "ERROR [$profile]: Stale or modified Nimony binaries detected in $root (failed .nimony.bin.sha256 check)." >&2
      (cd "$root" && sha256sum -c .nimony.bin.sha256 2>&1 || true) >&2
      return 1
    fi
    break
  done
  return 0
}

# Behavioral binary probe for NEXT/PATCH-* profiles (cached by combined binary SHA256).
# Proves the actual compiled bin/{nimony,nimsem,arkham,shoggoth,nifasm} binaries
# are real NEXT — NOT stale PIN binaries sitting in a c50870a1 checkout:
#   1. `check --fullCheck` rejects a move-only `=dup` probe with `'=dup' is not available`
#      (PIN prints Usage help and exits 0!).
#   2. `--cpu:x86v3` fails with `unknown CPU: x86v3`.
#   3. Native amd64 `for i in 0 ..< x.len: x[i] = 3.25'f32` outputs `3.25` across 17 lanes
#      (stale PIN arkham outputs `0.0`!).
v2_probe_next_binaries() {
  local bin=$1 profile=$2
  local real_bin bin_dir real_base combined_hash probe_root stamp manifest tool entry base perm
  real_bin="$(realpath "$bin" 2>/dev/null || printf '%s' "$bin")"
  bin_dir="$(dirname "$real_bin")"
  real_base="$(basename "$real_bin")"

  if [[ ! -x $real_bin ]]; then
    echo "ERROR [$profile]: Primary Nimony binary '$real_bin' is not executable." >&2
    return 1
  fi

  local -a explicit_tools=(
    nimsem shoggoth arkham nifasm nifler nifler2 niflink nifmake
    hexer nifc lengc hastur validator dagon pnak
  )
  local -A tracked=()
  tracked["$real_base"]=1

  manifest="probe-format=v4-vec
nimony=x:$(v2_full_file_hash "$real_bin")"

  for tool in "${explicit_tools[@]}"; do
    tracked["$tool"]=1
    if [[ -e "$bin_dir/$tool" ]]; then
      if [[ ! -x "$bin_dir/$tool" ]]; then
        echo "ERROR [$profile]: Companion binary '$bin_dir/$tool' is not executable." >&2
        return 1
      fi
      manifest="${manifest}
${tool}=x:$(v2_full_file_hash "$bin_dir/$tool")"
    else
      manifest="${manifest}
${tool}=missing"
    fi
  done

  if [[ -d $bin_dir ]]; then
    while IFS= read -r entry; do
      [[ -n $entry && -f $entry ]] || continue
      base="$(basename "$entry")"
      [[ -z ${tracked[$base]:-} ]] || continue
      perm="nx"
      [[ -x $entry ]] && perm="x"
      manifest="${manifest}
extra:${base}=${perm}:$(v2_full_file_hash "$entry")"
    done < <(find "$bin_dir" -maxdepth 1 \( -type f -o -type l \) 2>/dev/null | LC_ALL=C sort)
  fi

  combined_hash="$(printf '%s\n' "$manifest" | sha256sum | cut -c1-16)"
  probe_root="$V2_BUILD_ROOT/probe-next/v4-vec-$combined_hash"
  stamp="$probe_root.ok"
  if [[ -f $stamp ]] && [[ "$(cat "$stamp" 2>/dev/null || true)" == "$manifest" ]]; then
    return 0
  fi

  rm -rf "$probe_root" "$stamp"
  mkdir -p "$probe_root/xdg"
  local probe_dup="$probe_root/probe_dup.nim"
  local probe_lit="$probe_root/probe_lit.nim"
  cat >"$probe_dup" <<'NIM'
type NoCopy = object
  v: int
proc `=dup`(x: NoCopy): NoCopy {.error.}
var a = NoCopy(v: 1)
var b = a
NIM
  cat >"$probe_lit" <<'NIM'
import std/[assertions, syncio]
func fill(x: var openArray[float32]) {.noinline.} =
  for i in 0 ..< x.len: x[i] = 3.25'f32
var a = default(array[17, float32])
fill(a)
for i in 0 ..< a.len:
  if cast[uint32](a[i]) != 0x40500000'u32:
    failedAssertImpl("stale arkham f32 literal bug")
echo "3.25"
NIM

  local log1="$probe_root/fullcheck.log"
  local log2="$probe_root/v3flag.log"
  local log3="$probe_root/lit.log"
  local rc=0

  # 1. check --fullCheck must reject =dup (and not print Usage help).
  env -u SHOGGOTH_NO_VECTORIZE XDG_CACHE_HOME="$probe_root/xdg" "$bin" check --fullCheck --silentMake \
    "--nimcache:$probe_root/dup.cache" "$probe_dup" >"$log1" 2>&1 || rc=$?
  if (( rc == 0 )) || grep -Eq 'Usage:|unknown option' "$log1" || ! grep -Fq "'=dup' is not available" "$log1"; then
    echo "ERROR [$profile]: Behavioral probe 1 failed for $bin (check --fullCheck did not reject =dup; stale PIN binary?)" >&2
    cat "$log1" >&2
    return 1
  fi

  # 2. Legacy --cpu:x86v3 must be rejected.
  rc=0
  env -u SHOGGOTH_NO_VECTORIZE XDG_CACHE_HOME="$probe_root/xdg" "$bin" c --silentMake --cpu:x86v3 \
    "--nimcache:$probe_root/v3.cache" "-o:$probe_root/v3" "$probe_lit" >"$log2" 2>&1 || rc=$?
  if (( rc == 0 )) || ! grep -Fq "unknown CPU: x86v3" "$log2"; then
    echo "ERROR [$profile]: Behavioral probe 2 failed for $bin (legacy --cpu:x86v3 was not rejected; stale PIN binary?)" >&2
    cat "$log2" >&2
    return 1
  fi

  # 3. Native amd64 f32 literal loop must output 3.25 across all 17 lanes (not 0.0).
  #    Unset SHOGGOTH_NO_VECTORIZE strictly inside the probe so diagnostic caller
  #    runs never bypass vectorized arkham/shoggoth and poison the cache stamp.
  rc=0
  env -u SHOGGOTH_NO_VECTORIZE XDG_CACHE_HOME="$probe_root/xdg" "$bin" n -d:release --silentMake \
    "--nimcache:$probe_root/lit.cache" "-o:$probe_root/lit" "$probe_lit" >"$log3" 2>&1 || rc=$?
  if (( rc != 0 )); then
    echo "ERROR [$profile]: Behavioral probe 3 compile failed for $bin (native amd64 f32 literal probe)" >&2
    cat "$log3" >&2
    return 1
  fi
  local lit_out=""
  lit_out="$("$probe_root/lit" 2>&1)" || rc=$?
  if (( rc != 0 )) || [[ $lit_out != "3.25" ]]; then
    echo "ERROR [$profile]: Behavioral probe 3 execution failed for $bin (expected 3.25, got '$lit_out'; stale PIN arkham?)" >&2
    return 1
  fi

  printf '%s\n' "$manifest" >"$stamp"
  return 0
}

# Load an explicit compiler profile with strict SHA + binary integrity verification.
# Sets: V2_PROFILE, V2_NIMONY, V2_EXPECTED_SHA, V2_ACTUAL_SHA, V2_BIN_HASH,
#       V2_PATCH_ID, V2_HAS_FULLCHECK, V2_V3_FLAGS, V2_PROFILE_AVAILABLE,
#       V2_SHA_VERIFIED, V2_NEXT_VERIFIED, V2_PROFILE_DEFINES.
# Returns non-zero immediately if a configured binary has a mismatched SHA or
# cannot be verified (unless SIMDFONY_ALLOW_UNVERIFIED_SHA=1 for local runs, in
# which case V2_NEXT_VERIFIED stays 0 and -d:simdfonyVerifiedNextProfile is NEVER set).
v2_load_profile() {
  local profile=$1
  v2_discover_tools

  V2_PROFILE="$profile"
  V2_PROFILE_AVAILABLE=0
  V2_SHA_VERIFIED=0
  V2_NEXT_VERIFIED=0
  V2_NIMONY=""
  V2_EXPECTED_SHA=""
  V2_ACTUAL_SHA=""
  V2_BIN_HASH="none"
  V2_PATCH_ID="none"
  V2_HAS_FULLCHECK=0
  V2_V3_FLAGS=()
  V2_PROFILE_DEFINES=()

  case "$profile" in
    PIN)
      V2_NIMONY="$NIMONY_PIN"
      V2_EXPECTED_SHA="$V2_PIN_SHA"
      V2_HAS_FULLCHECK=0
      V2_V3_FLAGS=(--cpu:x86v3)
      ;;
    NEXT)
      V2_NIMONY="$NIMONY_NEXT"
      V2_EXPECTED_SHA="$V2_NEXT_SHA"
      V2_HAS_FULLCHECK=1
      V2_V3_FLAGS=(--cpu:amd64 --cpuExtension:x86v3)
      ;;
    PATCH-arm64)
      V2_NIMONY="$NIMONY_PATCH_ARM64"
      V2_EXPECTED_SHA="$V2_NEXT_SHA"
      V2_HAS_FULLCHECK=1
      V2_V3_FLAGS=(--cpu:amd64 --cpuExtension:x86v3)
      V2_PATCH_ID="arm64-vdup-$(v2_file_hash "$V2_REPO_ROOT/docs/nimony-arm64-vdup.patch")"
      ;;
    PATCH-amd64)
      V2_NIMONY="$NIMONY_PATCH_AMD64"
      V2_EXPECTED_SHA="$V2_NEXT_SHA"
      V2_HAS_FULLCHECK=1
      V2_V3_FLAGS=(--cpu:amd64 --cpuExtension:x86v3)
      V2_PATCH_ID="amd64-cmp-$(v2_file_hash "$V2_REPO_ROOT/docs/nimony-x64-cmp.patch")"
      ;;
    *)
      echo "Unknown V2 profile: $profile (expected PIN, NEXT, PATCH-arm64, PATCH-amd64)" >&2
      return 2
      ;;
  esac

  if [[ -n $V2_NIMONY && -x $V2_NIMONY ]]; then
    local real_bin arkham_bin
    real_bin="$(realpath "$V2_NIMONY" 2>/dev/null || printf '%s' "$V2_NIMONY")"
    arkham_bin="$(dirname "$real_bin")/arkham"
    V2_BIN_HASH="$(v2_hash_text "$(v2_file_hash "$real_bin"):$(v2_file_hash "$arkham_bin")")"

    v2_verify_bin_sha256 "$V2_NIMONY" "$profile" || return 1

    V2_ACTUAL_SHA="$(v2_nimony_rev "$V2_NIMONY")"

    if [[ $V2_ACTUAL_SHA == CONFLICT:* ]]; then
      echo "ERROR [$profile]: Conflicting Nimony revision metadata for $V2_NIMONY" >&2
      echo "  conflict: ${V2_ACTUAL_SHA#CONFLICT:}" >&2
      echo "  A symlink .nimony.rev must not disagree with the target checkout's Git HEAD or .nimony.rev." >&2
      return 1
    elif [[ -n $V2_ACTUAL_SHA ]]; then
      if [[ $V2_ACTUAL_SHA != "$V2_EXPECTED_SHA" ]]; then
        echo "ERROR [$profile]: Nimony SHA mismatch for $V2_NIMONY" >&2
        echo "  expected: $V2_EXPECTED_SHA" >&2
        echo "  actual  : $V2_ACTUAL_SHA" >&2
        echo "  Use tools/bootstrap.sh --profile $profile or point NIMONY_${profile//-/_} at the pinned revision." >&2
        return 1
      fi
      if [[ $profile != PIN ]]; then
        v2_probe_next_binaries "$V2_NIMONY" "$profile" || return 1
      fi
      V2_SHA_VERIFIED=1
      V2_PROFILE_AVAILABLE=1
      if [[ $profile == PIN ]]; then
        V2_PROFILE_DEFINES=(-d:simdfonyProfilePin)
      else
        V2_NEXT_VERIFIED=1
        V2_PROFILE_DEFINES=(-d:simdfonyVerifiedNextProfile)
      fi
    else
      if [[ ${SIMDFONY_ALLOW_UNVERIFIED_SHA:-0} == 1 ]]; then
        if [[ $profile != PIN ]]; then
          v2_probe_next_binaries "$V2_NIMONY" "$profile" || return 1
        fi
        echo "WARNING [$profile]: Cannot prove Nimony SHA for $V2_NIMONY (allowed via SIMDFONY_ALLOW_UNVERIFIED_SHA=1; V2_NEXT_VERIFIED=0)" >&2
        V2_ACTUAL_SHA="unverified-${V2_EXPECTED_SHA:0:8}"
        V2_SHA_VERIFIED=0
        V2_NEXT_VERIFIED=0
        V2_PROFILE_AVAILABLE=1
        if [[ $profile == PIN ]]; then
          V2_PROFILE_DEFINES=(-d:simdfonyProfilePin)
        else
          # NEVER set -d:simdfonyVerifiedNextProfile without genuine SHA verification!
          V2_PROFILE_DEFINES=()
        fi
      else
        echo "ERROR [$profile]: Cannot verify Nimony SHA for $V2_NIMONY (no accessible .git or .nimony.rev; expected $V2_EXPECTED_SHA)." >&2
        echo "  Bootstrap with: tools/bootstrap.sh --profile $profile" >&2
        echo "  Or for local ad-hoc runs only: SIMDFONY_ALLOW_UNVERIFIED_SHA=1" >&2
        return 1
      fi
    fi
  fi
}

# Build isolated output and nimcache paths strictly under build/v2-ci/.
# Usage: v2_artifact_paths <backend> <target> <cc> <flags_tag> <client_tag>
# Sets: V2_EXE, V2_CACHE, V2_LOG
v2_artifact_paths() {
  local backend=$1 target=$2 cc=$3 flags_tag=$4 client_tag=$5
  local short_sha="${V2_EXPECTED_SHA:0:8}"
  local hdr_hash vec_tag src_tag key_hash base_dir safe_client safe_cc
  hdr_hash="$(v2_headers_hash "$SIMDFONY_SRC")"
  if [[ -n ${SHOGGOTH_NO_VECTORIZE:-} ]]; then
    vec_tag="novec${SHOGGOTH_NO_VECTORIZE}"
  else
    vec_tag="vec"
  fi
  if [[ $SIMDFONY_SRC == src ]]; then
    src_tag="src"
  else
    src_tag="$(basename "$SIMDFONY_SRC")-$(v2_hash_text "$SIMDFONY_SRC")"
  fi
  safe_client="${client_tag//\//_}"
  safe_client="${safe_client// /_}"
  safe_cc="$(basename "$cc")"
  key_hash="$(v2_hash_text "${V2_PROFILE}|${V2_ACTUAL_SHA}|${V2_BIN_HASH}|${V2_PATCH_ID}|${src_tag}|${hdr_hash}|${vec_tag}|${backend}|${target}|${cc}|${flags_tag}|${safe_client}")"

  base_dir="$V2_BUILD_ROOT/${V2_PROFILE}-${short_sha}-${V2_PATCH_ID}/${backend}-${target}-${safe_cc}"
  mkdir -p "$base_dir/bin" "$base_dir/cache" "$base_dir/log"

  # Isolate Nimony's stdlib cache ($XDG_CACHE_HOME/nimony/stdlib) per profile,
  # patch, binary hash, and SHOGGOTH_NO_VECTORIZE strictly under build/v2-ci/.
  export XDG_CACHE_HOME="$V2_BUILD_ROOT/xdg/${V2_PROFILE}-${short_sha}-${V2_PATCH_ID}-${V2_BIN_HASH}-${vec_tag}"
  export ZIG_GLOBAL_CACHE_DIR="$V2_BUILD_ROOT/zig-cache"
  mkdir -p "$XDG_CACHE_HOME" "$ZIG_GLOBAL_CACHE_DIR"

  V2_EXE="$base_dir/bin/${safe_client}-${key_hash}"
  V2_CACHE="$base_dir/cache/${safe_client}-${key_hash}.cache"
  V2_LOG="$base_dir/log/${safe_client}-${key_hash}.log"
}

# Generate C cross/sanitizer compiler wrappers strictly inside build/v2-ci/cc/.
v2_prepare_cc_wrappers() {
  local cc_dir="$V2_BUILD_ROOT/cc"
  mkdir -p "$cc_dir"

  V2_ARM64_CC="$cc_dir/arm64-cc"
  cat >"$V2_ARM64_CC" <<SH
#!/bin/sh
exec "${ZIG:-zig}" cc -target aarch64-linux-musl -mcpu=baseline -Wno-unknown-warning-option "\$@"
SH
  chmod +x "$V2_ARM64_CC"

  V2_RVV_CC="$cc_dir/rvv-cc"
  cat >"$V2_RVV_CC" <<SH
#!/bin/sh
exec "${ZIG:-zig}" cc -target riscv64-linux-musl -mcpu=baseline+v -Wno-unknown-warning-option "\$@"
SH
  chmod +x "$V2_RVV_CC"

  V2_ASAN_CC="$cc_dir/asan-cc"
  cat >"$V2_ASAN_CC" <<SH
#!/bin/sh
exec "${CLANG:-clang}" -fsanitize=address,undefined -fno-sanitize=function -fno-sanitize-recover=all -fno-omit-frame-pointer "\$@"
SH
  chmod +x "$V2_ASAN_CC"
}

# Build (and cache) the pure-Nimony ELF/disassembly helper tools/audit/checkcodegen.nim
# using the active profile's Nimony compiler. Sets V2_CHECKCODEGEN.
v2_ensure_checkcodegen() {
  local src="$V2_REPO_ROOT/tools/audit/checkcodegen.nim"
  local src_hash key out_dir exe cache xdg
  src_hash="$(v2_file_hash "$src")"
  key="$(v2_hash_text "${V2_PROFILE}|${V2_BIN_HASH}|${src_hash}")"
  out_dir="$V2_BUILD_ROOT/tools"
  exe="$out_dir/checkcodegen-$key"
  cache="$out_dir/checkcodegen-$key.cache"
  xdg="$V2_BUILD_ROOT/xdg/${V2_PROFILE}-${V2_EXPECTED_SHA:0:8}-${V2_PATCH_ID}-${V2_BIN_HASH}-vec"
  mkdir -p "$out_dir" "$xdg"
  if [[ ! -x $exe ]]; then
    rm -rf "$cache" "$exe"
    XDG_CACHE_HOME="$xdg" "$V2_NIMONY" n -d:release --silentMake \
      --nimcache:"$cache" -o:"$exe" "$src"
  fi
  V2_CHECKCODEGEN="$exe"
}

# Run frontend check respecting profile capabilities (§3.0):
#   PIN  -> `nimony check` (never passes --fullCheck)
#   NEXT -> `nimony check --fullCheck` (never falls back to plain `check` on failure)
v2_run_check() {
  local cache_dir=$1 src_file=$2
  shift 2
  local -a args=(check --silentMake "--path:$SIMDFONY_SRC" "--nimcache:$cache_dir")
  if (( V2_HAS_FULLCHECK )); then
    args+=(--fullCheck)
  fi
  if (( ${#V2_PROFILE_DEFINES[@]} > 0 )); then
    args+=("${V2_PROFILE_DEFINES[@]}")
  fi
  "$V2_NIMONY" "${args[@]}" "$@" "$src_file"
}

v2_print_profile_header() {
  local v3_str="${V2_V3_FLAGS[*]}"
  local def_str="${V2_PROFILE_DEFINES[*]:-<none>}"
  echo "========================================================================"
  echo "Profile      : $V2_PROFILE"
  echo "Nimony       : ${V2_NIMONY:-<missing>}"
  echo "Expected SHA : $V2_EXPECTED_SHA"
  echo "Resolved SHA : ${V2_ACTUAL_SHA:-<n/a>} (verified=$V2_SHA_VERIFIED next-verified=$V2_NEXT_VERIFIED bin-hash=$V2_BIN_HASH)"
  echo "Profile defs : $def_str"
  echo "Patch ID     : $V2_PATCH_ID"
  echo "FullCheck    : $V2_HAS_FULLCHECK"
  echo "V3 flags     : $v3_str"
  echo "Source tree  : $SIMDFONY_SRC"
  echo "Build root   : $V2_BUILD_ROOT"
  echo "ArkhamSse2   : forbidden/unused on NEXT"
  echo "========================================================================"
}
