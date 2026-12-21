#!/usr/bin/env bash
# testes-jit/fuzz.sh -- differential fuzzing with fuzzgen.lua programs.
#   fuzz.sh [--seeds A..B] [--n NSTMTS] [--lua BIN] [--mode thr0,exit,t7] [--gen t2]
#   (modes: off def thr0 exit; tN = threshold N; tier S: spec0 specs1
#    specs7 specx, spN = thr0 + tier-S threshold N, see modeenv)
#   (--gen t2: fuzzgen_t2.lua, numeric-loop programs aimed at tier 2;
#    --gen str: fuzzgen_str.lua, string runtime, best with --stock)
#   --stock [BIN]: the reference run uses stock Lua (default
#    bench/.build/lua-stock) and the modes default to off,def,thr0,exit,
#    so runtime changes that affect every mode of LUA are caught too
# Each seed: generate (reference binary), run the reference under
# 'timeout 5' and each mode under 'timeout 15' (a seed near the limit must
# not fail a mode by load alone; a hang still does); outputs+exit status
# must match.  Reference timeout => the seed is discarded.  Seeds run in
# parallel.  Default seeds 1..200.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LUA=$HERE/.build/release/lua
REF=
MODES=
STOCKDEF=$(cd "$HERE/.." && pwd)/bench/.build/lua-stock
SEEDS=1..200
NST=40
GEN=fuzzgen.lua
GENARG=
TMO=5
MUT=
OUTDIR=
CPUS=${GATE_CPUS:-16-31}
while [ $# -gt 0 ]; do
  case "$1" in
    --seeds) SEEDS=$2; shift ;;
    --n) NST=$2; shift ;;
    --gen) GEN=fuzzgen_$2.lua; GENARG=$2; shift ;;
    --mutate) MUT=$2; shift ;;   # LUA_JIT_MUTATE for LUA's runs (mutate.sh)
    --out) OUTDIR=$2; shift ;;
    --lua) LUA=$(realpath "$2"); shift ;;
    --stock) if [ $# -gt 1 ] && [ -x "$2" ] && [ ! -d "$2" ]; then REF=$(realpath "$2"); shift; else REF=$STOCKDEF; fi ;;
    --mode|-m) MODES=${2//,/ }; shift ;;
    -h|--help) sed -n 2,7p "$0"; exit 0 ;;
    *) echo "fuzz: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
[ -x "$LUA" ] || { echo "fuzz: no binary $LUA (run testes-jit/check.sh first, or --lua BIN)"; exit 2; }
[ -z "$REF" ] || [ -x "$REF" ] || { echo "fuzz: no stock binary $REF (run bench/build-engines.sh)"; exit 2; }
[ -n "$MODES" ] || { [ -n "$REF" ] && MODES="off def thr0 exit" || MODES="thr0 exit"; }
A=${SEEDS%..*}; B=${SEEDS#*..}
OUT=${OUTDIR:-$HERE/.build/fuzz${GENARG:+-$GENARG}}; rm -rf "$OUT"; mkdir -p "$OUT"
modeenv() {
  case "$1" in
    off|ref)  echo "LUA_JIT=0" ;;
    def)  echo "LUA_JIT=1" ;;
    thr0) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0" ;;
    exit) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit" ;;
    t[0-9]*) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=${1#t}" ;;   # t1, t7: threshold N
    # tier S (stage S1): compile at once, every k-th guard fails, exits
    spec0)  echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_SPEC_THRESHOLD=0" ;;
    specs1) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_SPEC_THRESHOLD=0 LUA_JIT_SPEC_STRESS=1" ;;
    specs7) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_SPEC_THRESHOLD=0 LUA_JIT_SPEC_STRESS=7" ;;
    specx)  echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_SPEC_THRESHOLD=0 LUA_JIT_STRESS=exit" ;;
    sp[0-9]*) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_SPEC_THRESHOLD=${1#sp}" ;;  # sp1, sp7
    *) return 1 ;;
  esac
}
seed1() {      # seed -> prints one result line
  local s=$1 p="$OUT/p$1.lua" m
  run() { local t=$TMO; [ "$1" = ref ] || t=$((3 * TMO))
          (ulimit -S -s 1100; : | env -i PATH="$PATH" $(modeenv "$1") \
            ${MUT:+$([ "$1" != ref ] && echo LUA_JIT_MUTATE=$MUT)} timeout -k 1 "$t" "$2" "$p" \
            > "$OUT/p$s.$1" 2>&1; echo "exit=$?" >> "$OUT/p$s.$1"); }
  timeout 5 "${REF:-$LUA}" "$HERE/$GEN" "$s" "$NST" > "$p" 2>&1 || { echo "GENFAIL $s"; return; }
  run ref "${REF:-$LUA}"
  grep -q '^exit=\(124\|137\)$' "$OUT/p$s.ref" && { echo "DISCARD $s"; return; }
  for m in $MODES; do
    [ -z "$REF" ] && [ "$m" = off ] && continue
    run "$m" "$LUA"
    if ! cmp -s "$OUT/p$s.ref" "$OUT/p$s.$m"; then
      grep -q '^exit=\(124\|137\)$' "$OUT/p$s.$m" && echo "TIMEOUT $s $m" || echo "DIFF $s $m"; return
    fi
  done
  rm -f "$OUT"/p$s.*; echo "OK $s"
}
export -f seed1 modeenv; export LUA REF MODES NST TMO OUT HERE GEN MUT
T0=$(date +%s%N)
seq "$A" "$B" | taskset -c "$CPUS" xargs -P "$(taskset -c "$CPUS" nproc)" -n 1 bash -c 'seed1 "$1"' _ > "$OUT/results"
sort -k2 -n "$OUT/results" | grep -v '^OK' | while read -r st s m; do
  echo "$st seed $s ${m:-}  (program $OUT/p$s.lua; outputs $OUT/p$s.{ref,${m:-?}})"
  [ "$st" = DIFF ] && diff "$OUT/p$s.ref" "$OUT/p$s.$m" | head -6 | sed 's/^/    /'
  [ "$st" != DISCARD ] && echo "    rerun: testes-jit/fuzz.sh --seeds $s..$s --lua $LUA ${GENARG:+--gen $GENARG }${REF:+--stock $REF }--mode ${m:-thr0}"
done
nok=$(grep -c '^OK' "$OUT/results"); nd=$(grep -c '^DISCARD' "$OUT/results"); nt=$(wc -l < "$OUT/results")
nf=$((nt - nok - nd))
printf 'fuzz: seeds %s: %d ok, %d discarded, %d FAILED, %.1fs\n' "$SEEDS" "$nok" "$nd" "$nf" \
  "$(echo "($(date +%s%N) - $T0)/10^9" | bc -l)"
[ "$nf" = 0 ]
