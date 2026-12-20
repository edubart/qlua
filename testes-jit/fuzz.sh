#!/usr/bin/env bash
# testes-jit/fuzz.sh -- differential fuzzing with fuzzgen.lua programs.
#   fuzz.sh [--seeds A..B] [--n NSTMTS] [--lua BIN] [--mode thr0,exit] [--gen t2]
#   (--gen t2: fuzzgen_t2.lua, numeric-loop programs aimed at tier 2)
#   hidden: --jit-bin BIN  run the JIT modes with BIN instead
# Each seed: generate (reference binary), run with LUA_JIT=0 and each mode
# under 'timeout 5'; outputs+exit status must match.  Reference timeout =>
# the seed is discarded.  Seeds run in parallel.  Default seeds 1..200.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LUA=$HERE/.build/release/lua
JITBIN=
MODES="thr0 exit"
SEEDS=1..200
NST=40
GEN=fuzzgen.lua
TMO=5
CPUS=${GATE_CPUS:-4-31}
while [ $# -gt 0 ]; do
  case "$1" in
    --seeds) SEEDS=$2; shift ;;
    --n) NST=$2; shift ;;
    --gen) GEN=fuzzgen_$2.lua; shift ;;
    --lua) LUA=$(realpath "$2"); shift ;;
    --jit-bin) JITBIN=$(realpath "$2"); shift ;;
    --mode|-m) MODES=${2//,/ }; shift ;;
    -h|--help) sed -n 2,7p "$0"; exit 0 ;;
    *) echo "fuzz: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
[ -x "$LUA" ] || { echo "fuzz: no binary $LUA (run gate.sh --config release first, or --lua BIN)"; exit 2; }
A=${SEEDS%..*}; B=${SEEDS#*..}
OUT=$HERE/.build/fuzz; rm -rf "$OUT"; mkdir -p "$OUT"
modeenv() {
  case "$1" in
    off)  echo "LUA_JIT=0" ;;
    thr0) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0" ;;
    exit) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit" ;;
    force) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_FORCE=1" ;;
    *) return 1 ;;
  esac
}
seed1() {      # seed -> prints one result line
  local s=$1 p="$OUT/p$1.lua" m bin rc
  run() { (ulimit -S -s 1100; : | env -i PATH="$PATH" $(modeenv "$1") timeout -k 1 "$TMO" "$2" "$p" \
            > "$OUT/p$s.$1" 2>&1; echo "exit=$?" >> "$OUT/p$s.$1"); }
  timeout 5 "$LUA" "$HERE/$GEN" "$s" "$NST" > "$p" 2>&1 || { echo "GENFAIL $s"; return; }
  run off "$LUA"
  grep -q '^exit=\(124\|137\)$' "$OUT/p$s.off" && { echo "DISCARD $s"; return; }
  for m in $MODES; do
    bin=$LUA; [ -n "$JITBIN" ] && bin=$JITBIN
    run "$m" "$bin"
    if ! cmp -s "$OUT/p$s.off" "$OUT/p$s.$m"; then
      grep -q '^exit=\(124\|137\)$' "$OUT/p$s.$m" && echo "TIMEOUT $s $m" || echo "DIFF $s $m"; return
    fi
  done
  rm -f "$OUT"/p$s.*; echo "OK $s"
}
export -f seed1 modeenv; export LUA JITBIN MODES NST TMO OUT HERE GEN
T0=$(date +%s%N)
seq "$A" "$B" | taskset -c "$CPUS" xargs -P "$(taskset -c "$CPUS" nproc)" -n 1 bash -c 'seed1 "$1"' _ > "$OUT/results"
sort -k2 -n "$OUT/results" | grep -v '^OK' | while read -r st s m; do
  echo "$st seed $s ${m:-}  (program $OUT/p$s.lua; outputs $OUT/p$s.{off,${m:-?}})"
  [ "$st" = DIFF ] && diff "$OUT/p$s.off" "$OUT/p$s.$m" | head -6 | sed 's/^/    /'
  [ "$st" != DISCARD ] && echo "    rerun: testes-jit/fuzz.sh --seeds $s..$s --lua $LUA ${JITBIN:+--jit-bin $JITBIN }--mode ${m:-thr0}"
done
nok=$(grep -c '^OK' "$OUT/results"); nd=$(grep -c '^DISCARD' "$OUT/results"); nt=$(wc -l < "$OUT/results")
nf=$((nt - nok - nd))
printf 'fuzz: seeds %s: %d ok, %d discarded, %d FAILED, %.1fs\n' "$SEEDS" "$nok" "$nd" "$nf" \
  "$(echo "($(date +%s%N) - $T0)/10^9" | bc -l)"
[ "$nf" = 0 ]
