#!/usr/bin/env bash
# Sourced by the PIN and NEXT loop suites from the repository root.
source tools/env.sh
source tools/cases.sh

init_t6() {
  local profile=$1 parent=$2 cli_src="$SIMDFONY_SRC"
  shift 2
  while (( $# )); do
    case "$1" in
      --src) shift; cli_src="${1:?--src requires a directory}" ;;
      --src=*) cli_src="${1#*=}" ;;
      *) echo "ERROR: unknown argument: $1" >&2; exit 2 ;;
    esac
    shift
  done
  v2_set_src "$ORIG_PWD" "$cli_src"
  v2_load_profile "$profile"
  (( V2_PROFILE_AVAILABLE )) || { echo "ERROR: $profile Nimony unavailable" >&2; exit 1; }

  v2_temp_dir "$parent" simdfony
  CACHE_ROOT="$tmp"
  export XDG_CACHE_HOME="$CACHE_ROOT/xdg"
  export ZIG_GLOBAL_CACHE_DIR="${ZIG_GLOBAL_CACHE_DIR:-$V2_BUILD_ROOT/zig-cache}"
  mkdir -p "$XDG_CACHE_HOME" "$ZIG_GLOBAL_CACHE_DIR"
  CHECKT6="$CACHE_ROOT/checkt6"
  "$V2_NIMONY" n --silentMake -d:release --nimcache:"$CHECKT6.cache" -o:"$CHECKT6" tools/audit/checkt6.nim
}
