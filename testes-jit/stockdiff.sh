#!/usr/bin/env bash
# testes-jit/stockdiff.sh -- differential test against STOCK Lua 5.5.1: every
# cases/*.lua runs under the stock binary (reference) and under the JIT
# binary in modes off, def, thr0 and exit; stdout+stderr+exit status must be
# identical.  Catches runtime changes (string library, tables, ...) that
# diff.sh cannot see (it compares one binary against itself).
#   stockdiff.sh [--lua BIN] [--stock BIN] [--mode off,def,thr0,exit] [CASE ...]
# Default binaries: ./lua of the tree and bench/.build/lua-stock (built by
# bench/build-engines.sh).  All runs in parallel, each under 'timeout 10'.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(dirname "$HERE")
LUA=$ROOT/lua
STOCK=$ROOT/bench/.build/lua-stock
[ -x "$STOCK" ] || STOCK=$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/../bench/.build/lua-stock
MODES="off def thr0 exit"
TMO=${DIFF_TIMEOUT:-10}
CPUS=${GATE_CPUS:-16-31}
CASES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --lua) LUA=$(realpath "$2"); shift ;;
    --stock) STOCK=$(realpath "$2"); shift ;;
    --mode|-m) MODES=${2//,/ }; shift ;;
    -h|--help) sed -n 2,9p "$0"; exit 0 ;;
    *) c=${1##*/}; CASES+=("$HERE/cases/${c%.lua}.lua") ;;
  esac
  shift
done
[ -x "$LUA" ] || { echo "stockdiff: no binary $LUA"; exit 2; }
[ -x "$STOCK" ] || { echo "stockdiff: no stock binary $STOCK (run bench/build-engines.sh)"; exit 2; }
[ ${#CASES[@]} = 0 ] && CASES=($(ls "$HERE"/cases/*.lua | grep -v '/_'))
OUT=$HERE/.build/stockdiff; rm -rf "$OUT"; mkdir -p "$OUT"
modeenv() {
  case "$1" in
    stock|off) echo "LUA_JIT=0" ;;
    def)  echo "LUA_JIT=1" ;;
    thr0) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0" ;;
    exit) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit" ;;
    *) echo "stockdiff: unknown mode $1" >&2; return 1 ;;
  esac
}
run1() {       # mode casefile -> $OUT/<case>.<mode>
  local m=$1 f=$2 bin=$LUA n; n=$(basename "$f" .lua)
  [ "$m" = stock ] && bin=$STOCK
  (cd "$HERE/cases" && ulimit -S -s 1100 && : | env -i PATH="$PATH" $(modeenv "$m") \
     timeout -k 2 "$TMO" "$bin" "$n.lua" > "$OUT/$n.$m" 2>&1; echo "exit=$?" >> "$OUT/$n.$m")
}
export -f run1 modeenv; export LUA STOCK TMO OUT HERE
T0=$(date +%s%N)
for f in "${CASES[@]}"; do for m in stock $MODES; do echo "$m $f"; done; done |
  taskset -c "$CPUS" xargs -P "$(taskset -c "$CPUS" nproc)" -L 1 bash -c 'run1 "$@"' _
fail=0; n=0
for f in "${CASES[@]}"; do
  c=$(basename "$f" .lua); n=$((n+1))
  if grep -q '^exit=\(124\|137\)$' "$OUT/$c.stock"; then echo "TIMEOUT(stock): $c"; fail=$((fail+1)); continue; fi
  for m in $MODES; do
    if ! cmp -s "$OUT/$c.stock" "$OUT/$c.$m"; then
      fail=$((fail+1))
      grep -q '^exit=\(124\|137\)$' "$OUT/$c.$m" && echo "TIMEOUT: $c [$m]" || echo "DIFF: $c [$m]"
      diff "$OUT/$c.stock" "$OUT/$c.$m" | head -8 | sed 's/^/    /'
      echo "    rerun: testes-jit/stockdiff.sh --mode $m $c   (outputs: $OUT/$c.{stock,$m})"
    fi
  done
done
printf 'stockdiff: %d cases x stock vs (%s): %s, %.1fs\n' "$n" "$MODES" \
  "$([ $fail = 0 ] && echo "ALL SAME" || echo "$fail FAILED")" "$(echo "($(date +%s%N) - $T0)/10^9" | bc -l)"
[ $fail = 0 ]
