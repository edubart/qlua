#!/usr/bin/env bash
# testes-jit/stockdiff.sh -- differential test against STOCK Lua 5.5.1: every
# cases/*.lua runs under bench/.build/lua-stock (reference) and under the JIT
# binary in modes off (LUA_JIT=0), default, thr0, exit; stdout+stderr+exit
# status must be byte-identical.  Catches runtime changes that diff.sh misses.
#   stockdiff.sh [--lua BIN] [--stock BIN] [--mode off,def,thr0,exit] [--out DIR]
#                [CASE|FILE ...]
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LUA=$HERE/../lua
STOCK=$HERE/../bench/.build/lua-stock
MODES="off def thr0 exit"
TMO=${DIFF_TIMEOUT:-30}   # only for hangs: some cases take 5 s on a busy machine
. "$HERE/pool.sh"
OUT=$HERE/.build/stockdiff
CASES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --lua) LUA=$(realpath "$2"); shift ;;
    --stock) STOCK=$(realpath "$2"); shift ;;
    --mode|-m) MODES=${2//,/ }; shift ;;
    --out) OUT=$(realpath -m "$2"); shift ;;
    -h|--help) sed -n 2,7p "$0"; exit 0 ;;
    *) if [ -f "$1" ]; then CASES+=("$(realpath "$1")"); else c=${1##*/}; CASES+=("$HERE/cases/${c%.lua}.lua"); fi ;;
  esac
  shift
done
LUA=$(realpath "$LUA"); STOCK=$(realpath "$STOCK")
[ -x "$LUA" ] || { echo "stockdiff: no binary $LUA"; exit 2; }
[ -x "$STOCK" ] || { echo "stockdiff: no stock binary $STOCK (run bench/build-engines.sh)"; exit 2; }
[ ${#CASES[@]} = 0 ] && CASES=($(ls "$HERE"/cases/*.lua | grep -v '/_'))
rm -rf "$OUT"; mkdir -p "$OUT/ref" "$OUT/jit"
# both binaries run as plain 'lua' (argv[0] appears in error messages)
ln -s "$STOCK" "$OUT/ref/lua"; ln -s "$LUA" "$OUT/jit/lua"
modeenv() {
  case "$1" in
    ref)  echo "" ;;
    off)  echo "LUA_JIT=0" ;;
    def)  echo "LUA_JIT=1 LUA_JIT_THRESHOLD=64" ;;
    thr0) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0" ;;
    tier1) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_TIER=1" ;;
    exit) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit" ;;
    r[0-9]*) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_T2REGS=${1#r}" ;;  # (as in fuzz.sh)
    *) echo "stockdiff: unknown mode $1" >&2; return 1 ;;
  esac
}
run1() {       # mode casefile -> $OUT/<case>.<mode>
  local m=$1 f=$2 dir=$OUT/jit n; n=$(basename "$f" .lua)
  [ "$m" = ref ] && dir=$OUT/ref
  (cd "$(dirname "$f")" && ulimit -S -s 1100 && : | env -i PATH="$dir:$PATH" LC_ALL=C $(modeenv "$m") \
     timeout -k 2 "$TMO" lua "$n.lua" > "$OUT/$n.$m" 2>&1; echo "exit=$?" >> "$OUT/$n.$m")
}
export -f run1 modeenv; export TMO OUT
T0=$(date +%s%N)
for f in "${CASES[@]}"; do for m in ref $MODES; do echo "run1 $m $f"; done; done |
  runjobs "${OUT##*/}"
fail=0; n=0
for f in "${CASES[@]}"; do
  c=$(basename "$f" .lua); n=$((n+1))
  if grep -q '^exit=\(124\|137\)$' "$OUT/$c.ref"; then echo "TIMEOUT(ref): $c"; fail=$((fail+1)); continue; fi
  for m in $MODES; do
    if ! cmp -s "$OUT/$c.ref" "$OUT/$c.$m"; then
      fail=$((fail+1))
      grep -q '^exit=\(124\|137\)$' "$OUT/$c.$m" && echo "TIMEOUT: $c [$m]" || echo "DIFF: $c [$m]"
      diff "$OUT/$c.ref" "$OUT/$c.$m" | head -8 | sed 's/^/    /'
      echo "    rerun: testes-jit/stockdiff.sh --mode $m $f   (outputs: $OUT/$c.{ref,$m})"
    fi
  done
done
printf 'stockdiff: %d cases x (stock vs %s): %s, %.1fs\n' "$n" "$MODES" \
  "$([ $fail = 0 ] && echo OK || echo "$fail FAILED")" "$(( ($(date +%s%N)-T0)/1000000 ))e-3"
[ $fail = 0 ]
