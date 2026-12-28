#!/usr/bin/env bash
# Resolve caller-supplied paths before handing them to tools run at repo root.
V2_REPO_ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Keep the caller's base when CI passes relative overrides to child scripts.
for v2_dir in V2_API_OUT V2_AUDIT_OUT V2_ALLOCATIONS_OUT V2_COMPAT_OUT V2_MUTATIONS_OUT \
              V2_T6_CACHE_ROOT V2_T6B_CACHE_ROOT; do
  if [[ -n ${!v2_dir:-} && ${!v2_dir} != /* ]]; then
    printf -v "$v2_dir" '%s/%s' "${ORIG_PWD:-$PWD}" "${!v2_dir}"
  fi
done
unset v2_dir

v2_output_path() {
  local -n dir=$1
  local fd
  if [[ $dir != /* ]]; then dir="${ORIG_PWD:-$PWD}/$dir"; fi
  if [[ $dir == *[[:space:]]* ]]; then
    # nifmake splits cache paths at whitespace. This alias lasts only for this process.
    mkdir -p -- "$dir" || return 1
    exec {fd}< "$dir" || return 1
    if [[ ! /proc/$BASHPID/fd/$fd -ef $dir ]]; then
      echo "ERROR: output paths with spaces require Linux procfs: $dir" >&2
      return 1
    fi
    dir="/proc/$BASHPID/fd/$fd"
  fi
}

V2_BUILD_ROOT="${V2_BUILD_ROOT:-$V2_REPO_ROOT/build/v2-ci}"
v2_output_path V2_BUILD_ROOT
export V2_BUILD_ROOT

# One private scratch directory per script. Never clean the configured parent.
v2_temp_dir() {
  local parent=$1
  v2_output_path parent || return 1
  mkdir -p -- "$parent" || return 1
  tmp="$(mktemp -d "$parent/$2.XXXXXXXX")" || return 1
  readonly tmp
  trap 'rm -rf -- "$tmp"' EXIT
}

v2_set_src() {
  local caller=$1 requested="${2-${SRC_DIR:-${SIMDFONY_SRC:-$V2_REPO_ROOT/src}}}"
  [[ -n $requested ]] || { echo "ERROR: --src requires a directory" >&2; return 2; }
  if [[ $requested != /* ]]; then requested="$caller/$requested"; fi
  [[ -d $requested ]] || { echo "ERROR: source directory not found: $requested" >&2; return 1; }
  requested="$(realpath -e -- "$requested")" || return 1
  # nifmake splits plugin arguments at whitespace. Keep the alias stable for NIF symbols.
  if [[ $requested == *[[:space:]]* ]]; then
    local link key
    key="$(printf '%s' "$requested" | sha256sum | cut -d' ' -f1)" || return 1
    link="$V2_BUILD_ROOT/sources/$key"
    mkdir -p "$V2_BUILD_ROOT/sources" || return 1
    if ! ln -sT -- "$requested" "$link" 2>/dev/null && [[ ! $link -ef $requested ]]; then
      echo "ERROR: cannot alias source directory: $requested" >&2
      return 1
    fi
    requested="$link"
  fi
  SRC_DIR="$(realpath -s --relative-to="$V2_REPO_ROOT" -- "$requested")" || return 1
  export SRC_DIR SIMDFONY_SRC="$SRC_DIR"
}
