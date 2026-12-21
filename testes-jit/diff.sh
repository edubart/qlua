#!/usr/bin/env bash
# testes-jit/diff.sh -- differential test: every cases/*.lua runs with LUA_JIT=0
# (reference) and in each JIT mode of the SAME binary; stdout+stderr+exit
# status must be identical.  All runs in parallel, each under 'timeout 10'.
#   diff.sh [--lua BIN] [--mode thr0,exit] [CASE ...]    (CASE: name or path)
#   hidden: --jit-bin BIN  run the JIT modes with BIN instead (compare 2 binaries)
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LUA=$HERE/.build/release/lua
JITBIN=
MODES="thr0 exit"
TMO=${DIFF_TIMEOUT:-10}
CPUS=${GATE_CPUS:-4-31}
CASES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --lua) LUA=$(realpath "$2"); shift ;;
    --jit-bin) JITBIN=$(realpath "$2"); shift ;;
    --mode|-m) MODES=${2//,/ }; shift ;;
    -h|--help) sed -n 2,6p "$0"; exit 0 ;;
    *) c=${1##*/}; CASES+=("$HERE/cases/${c%.lua}.lua") ;;
  esac
  shift
done
[ -x "$LUA" ] || { echo "diff: no binary $LUA (run gate.sh --config release first, or --lua BIN)"; exit 2; }
[ ${#CASES[@]} = 0 ] && CASES=($(ls "$HERE"/cases/*.lua | grep -v '/_'))
OUT=$HERE/.build/diff; rm -rf "$OUT"; mkdir -p "$OUT"
modeenv() {
  case "$1" in
    off)  echo "LUA_JIT=0" ;;
    thr0) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0" ;;
    exit) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit" ;;
    force) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_FORCE=1" ;;
    recd1) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_REC_DEPTH=1" ;;
    recd3) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_REC_DEPTH=3" ;;
    *) echo "diff: unknown mode $1" >&2; return 1 ;;
  esac
}
run1() {       # mode casefile -> $OUT/<case>.<mode>
  local m=$1 f=$2 bin=$LUA n; n=$(basename "$f" .lua)
  [ "$m" != off ] && [ -n "$JITBIN" ] && bin=$JITBIN
  (cd "$HERE/cases" && ulimit -S -s 1100 && : | env -i PATH="$PATH" $(modeenv "$m") \
     timeout -k 2 "$TMO" "$bin" "$n.lua" > "$OUT/$n.$m" 2>&1; echo "exit=$?" >> "$OUT/$n.$m")
}
export -f run1 modeenv; export LUA JITBIN TMO OUT HERE
T0=$(date +%s%N)
for f in "${CASES[@]}"; do for m in off $MODES; do echo "$m $f"; done; done |
  taskset -c "$CPUS" xargs -P "$(taskset -c "$CPUS" nproc)" -L 1 bash -c 'run1 "$@"' _
fail=0; n=0
for f in "${CASES[@]}"; do
  c=$(basename "$f" .lua); n=$((n+1))
  if grep -q '^exit=\(124\|137\)$' "$OUT/$c.off"; then echo "TIMEOUT(ref): $c"; fail=$((fail+1)); continue; fi
  for m in $MODES; do
    if ! cmp -s "$OUT/$c.off" "$OUT/$c.$m"; then
      fail=$((fail+1))
      grep -q '^exit=\(124\|137\)$' "$OUT/$c.$m" && echo "TIMEOUT: $c [$m]" || echo "DIFF: $c [$m]"
      diff "$OUT/$c.off" "$OUT/$c.$m" | head -8 | sed 's/^/    /'
      echo "    rerun: testes-jit/diff.sh --lua $LUA ${JITBIN:+--jit-bin $JITBIN }--mode $m $c   (outputs: $OUT/$c.{off,$m})"
    fi
  done
done
printf 'diff: %d cases x (off + %s): %s, %.1fs\n' "$n" "$MODES" \
  "$([ $fail = 0 ] && echo "ALL SAME" || echo "$fail FAILED")" "$(echo "($(date +%s%N) - $T0)/10^9" | bc -l)"
[ $fail = 0 ]
