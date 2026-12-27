#!/usr/bin/env bash
# V2 public import gate (§4.2, §10.1):
# 1. Compiles every public V2 module individually and every ordered pair (a != b)
#    with qualified symbol resolution checks.
# 2. Verifies root `simdfony` does NOT leak removed/non-root symbols
#    (Pack, Lane, ActivePack, SimdLevel, detectSimd, simdLoop, U8s, F32s).
# 3. Verifies plain `import simdfony` does NOT invoke or build any compiler plugin
#    (with a positive control using `simdfony/loops` `{.simdLoop.}` that DOES).
set -euo pipefail
ORIG_PWD="$PWD"
cd "$(dirname "$0")/.."
export LC_ALL=C

NIMONY=${NIMONY:-nimony}
RAW_SRC="${SRC_DIR:-${SIMDFONY_SRC:-src}}"
if [[ $RAW_SRC != /* && $ORIG_PWD != "$PWD" && -e "$ORIG_PWD/$RAW_SRC" ]]; then
  SRC_DIR="$(cd "$ORIG_PWD" && realpath "$RAW_SRC" 2>/dev/null || printf '%s/%s' "$ORIG_PWD" "$RAW_SRC")"
else
  SRC_DIR="$RAW_SRC"
fi
export SRC_DIR="$SRC_DIR"
export SIMDFONY_SRC="$SRC_DIR"
OUT_ROOT="$PWD/build/v2-gates"
mkdir -p "$OUT_ROOT"
tmp=$(mktemp -d "$OUT_ROOT/imports.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

modules=(
  simdfony
  simdfony/execution
  simdfony/bytes
  simdfony/byteTypes
  simdfony/f32
  simdfony/packs
  simdfony/blocks
  simdfony/half
  simdfony/fixed
  simdfony/loops
)

# Verify all expected modules exist before running the matrix.
for m in "${modules[@]}"; do
  if [[ ! -f "$SRC_DIR/$m.nim" ]]; then
    echo "Missing V2 public module: $SRC_DIR/$m.nim" >&2
    exit 1
  fi
done

probe() {
  local m=${1##*/}
  case "$m" in
    simdfony)
      echo "let e_${m}: ${m}.Execution = ${m}.autoSelect"
      echo "let s_${m} = \"abc\""
      echo "discard ${m}.findByte(s_${m}, 0, 97'u8)"
      echo "let fx_${m} = [1'f32, 2'f32]"
      echo "discard ${m}.dotOrdered(fx_${m}, fx_${m})"
      echo "discard e_${m}"
      ;;
    execution)
      echo "let e_${m}: ${m}.Execution = ${m}.max512"
      echo "discard e_${m}"
      ;;
    bytes)
      echo "let r_${m}: ${m}.ByteRun = ${m}.scanUntil2OrBelow(\"abc\", 0, 0x22'u8, 0x5C'u8, 0x20'u8)"
      echo "var b_${m} = [1'u8, 2'u8]"
      echo "discard ${m}.keepBytes[${m}.byteNe](b_${m}, 1'u8)"
      echo "discard r_${m}"
      ;;
    byteTypes)
      echo "let r_${m}: ${m}.ByteRun = (stop: 0, nonAscii: false)"
      echo "let c_${m}: ${m}.ByteCmp = ${m}.byteGe"
      echo "discard r_${m}; discard c_${m}"
      ;;
    f32)
      echo "var fy_${m} = [1'f32, 2'f32]"
      echo "${m}.axpy(fy_${m}, fy_${m}, 2'f32)"
      echo "discard ${m}.dotWide(fy_${m}, fy_${m})"
      ;;
    packs)
      echo "func id_${m}[T: ${m}.Lane](x: T): T = ${m}.Pack[1, T].splat(x)[0]"
      echo "discard id_${m}(1'u8)"
      ;;
    blocks)
      echo "discard default(${m}.ActiveMask[4])"
      ;;
    half)
      echo "let h_${m} = ${m}.toHalfBits(1.0'f32)"
      echo "discard ${m}.fromHalfBits(h_${m})"
      ;;
    fixed)
      echo "let bx_${m} = [1'u8, 2'u8]"
      echo "discard bx_${m}"
      ;;
    loops)
      echo "func addOne_${m}(dst: var openArray[float32]; a: openArray[float32]) {.simdLoop.} ="
      echo "  for i in 0 ..< dst.len: dst[i] = a[i] + a[i]"
      ;;
  esac
}

echo "=== 1. Individual public module imports (${#modules[@]} modules) ==="
for a in "${modules[@]}"; do
  f="$tmp/solo_${a##*/}.nim"
  { echo "import $a"; probe "$a"; } >"$f"
  "$NIMONY" check --silentMake --path:"$SRC_DIR" --nimcache:"$tmp/cache-solo-${a##*/}" "$f"
done
echo "Individual imports ok (${#modules[@]}/${#modules[@]})"

echo "=== 2. Ordered public import pairs ($(( ${#modules[@]} * (${#modules[@]} - 1) )) pairs) ==="
pairs=0
for a in "${modules[@]}"; do
  for b in "${modules[@]}"; do
    [[ "$a" != "$b" ]] || continue
    f="$tmp/pair_${a##*/}_${b##*/}.nim"
    { echo "import $a, $b"; probe "$a"; probe "$b"; } >"$f"
    "$NIMONY" check --silentMake --path:"$SRC_DIR" --nimcache:"$tmp/cache-pair" "$f"
    pairs=$((pairs + 1))
  done
done
echo "Ordered import pairs ok ($pairs/$pairs)"

echo "=== 3. Root facade negative-leak checks (Pack, Lane, ActivePack, SimdLevel, detectSimd, simdLoop, U8s, F32s) ==="
for sym in Pack Lane ActivePack SimdLevel detectSimd simdLoop U8s F32s; do
  f="$tmp/leak_${sym}.nim"
  cat >"$f" <<NIM
import simdfony
discard simdfony.${sym}
NIM
  if "$NIMONY" check --silentMake --path:"$SRC_DIR" --nimcache:"$tmp/cache-leak-${sym}" "$f" >"$tmp/leak_${sym}.out" 2>&1; then
    echo "FAIL: root simdfony leaked forbidden symbol: $sym" >&2
    exit 1
  fi
done
echo "Root facade boundary ok (0 leaked symbols)"

echo "=== 4. Plain 'import simdfony' must NOT build or spawn any compiler plugin ==="
cat >"$tmp/plain_client.nim" <<'NIM'
import simdfony, std/syncio
let s = "  123,abc\"tail"
let p = skipWhileIn(s, 0, [0x20'u8, 0x09, 0x0A, 0x0D])
var y = [1'f32, 2'f32, 3'f32]
axpy(y, y, 2'f32)
echo p, " ", dotOrdered(y, y)
NIM
mkdir -p "$tmp/cache-plain"
"$NIMONY" n -d:release --silentMake --path:"$SRC_DIR" \
  --nimcache:"$tmp/cache-plain" -o:"$tmp/plain_client" -r "$tmp/plain_client.nim" >/dev/null
if grep -rq "expandloops" "$tmp/cache-plain" 2>/dev/null; then
  echo "FAIL: plain 'import simdfony' built/referenced plugin artifacts in nimcache" >&2
  exit 1
fi

# Positive control: simdfony/loops WITH {.simdLoop.} MUST reference/build expandloops in nimcache
cat >"$tmp/loop_client.nim" <<'NIM'
import simdfony/loops
func doubleIt(dst: var openArray[float32]; a: openArray[float32]) {.simdLoop.} =
  for i in 0 ..< dst.len: dst[i] = a[i] + a[i]
var x = [1'f32, 2'f32, 3'f32, 4'f32]
doubleIt(x, x)
NIM
mkdir -p "$tmp/cache-loop"
"$NIMONY" n -d:release --silentMake --path:"$SRC_DIR" \
  --nimcache:"$tmp/cache-loop" -o:"$tmp/loop_client" -r "$tmp/loop_client.nim" >/dev/null
if ! grep -rq "expandloops" "$tmp/cache-loop" 2>/dev/null; then
  echo "FAIL: positive control for simdLoop plugin detection found no expandloops reference in nimcache" >&2
  exit 1
fi
echo "No-plugin guarantee ok (plain import simdfony built 0 plugin artifacts; positive control detected expandloops)"
echo "V2 imports gate ALL PASSED"
