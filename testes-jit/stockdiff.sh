#!/usr/bin/env bash
# testes-jit/stockdiff.sh -- differential test against STOCK Lua 5.5.1:
# every cases/*.lua runs under bench/.build/lua-stock (reference) and under
# the JIT binary in modes off, def, thr0, exit (and thr1/thr2/thr3/thr64
# with --osr); stdout+stderr+exit status must be byte-identical.
# Unlike diff.sh this sees runtime changes that affect the JIT-off mode too.
#   stockdiff.sh [--lua BIN] [--stock BIN] [--mode off,def,thr0,exit] [--osr]
#                [--dir DIR] [CASE ...]
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
LUA=$ROOT/lua
STOCK=$ROOT/bench/.build/lua-stock
[ -x "$STOCK" ] || STOCK=$(git -C "$ROOT" worktree list --porcelain | sed -n '1s/^worktree //p')/bench/.build/lua-stock
MODES="off def thr0 exit"
TMO=${DIFF_TIMEOUT:-10}
CPUS=${GATE_CPUS:-16-31}
DIR=$HERE/cases
CASES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --lua) LUA=$(realpath "$2"); shift ;;
    --stock) STOCK=$(realpath "$2"); shift ;;
    --mode|-m) MODES=${2//,/ }; shift ;;
    --osr) MODES="$MODES thr1 thr2 thr3 thr64" ;;
    --dir) DIR=$(realpath "$2"); shift ;;
    -h|--help) sed -n 2,8p "$0"; exit 0 ;;
    *) c=${1##*/}; CASES+=("$DIR/${c%.lua}.lua") ;;
  esac
  shift
done
[ -x "$LUA" ] || { echo "stockdiff: no binary $LUA"; exit 2; }
[ -x "$STOCK" ] || { echo "stockdiff: no stock binary (run bench/build-engines.sh)"; exit 2; }
[ ${#CASES[@]} = 0 ] && CASES=($(ls "$DIR"/*.lua | grep -v '/_'))
OUT=$HERE/.build/stockdiff; rm -rf "$OUT"; mkdir -p "$OUT"
modeenv() {
  case "$1" in
    stock|off) echo "LUA_JIT=0" ;;
    def)  echo "LUA_JIT=1" ;;
    thr*) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=${1#thr}" ;;
    exit) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit" ;;
    *) echo "stockdiff: unknown mode $1" >&2; return 1 ;;
  esac
}
run1() {       # mode casefile -> $OUT/<case>.<mode>
  local m=$1 f=$2 bin=$LUA n; n=$(basename "$f" .lua)
  [ "$m" = stock ] && bin=$STOCK
  (cd "$(dirname "$f")" && ulimit -S -s 1100 && : | env -i PATH="$PATH" LC_ALL=C ${STOCKDIFF_ENV:-} $(modeenv "$m") \
     timeout -k 2 "$TMO" "$bin" "$n.lua" 2>&1 | sed "s#^$bin:#lua:#" > "$OUT/$n.$m";
     echo "exit=${PIPESTATUS[1]}" >> "$OUT/$n.$m")
}
export -f run1 modeenv; export LUA STOCK TMO OUT STOCKDIFF_ENV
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
    fi
  done
done
printf 'stockdiff: %d cases x (stock vs %s): %d mismatches, %.1fs\n' "$n" "$MODES" "$fail" \
  "$(( ($(date +%s%N) - T0) / 1000000 ))e-3"
[ $fail = 0 ]
