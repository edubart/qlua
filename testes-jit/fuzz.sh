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
#   --mode none: only the reference runs (stability check of a generator)
# Each seed: generate (reference binary), run the reference under
# 'timeout 5' and each mode under 'timeout 15' (a seed near the limit must
# not fail a mode by load alone; a hang still does); outputs+exit status
# must match.  Reference timeout => the seed is discarded.  Seeds run in
# parallel.  Default seeds 1..200.
# Stability filter: the reference runs REFRUNS times (default 3; stock Lua
# draws a new string-hash seed, ASLR layout and time per process).  A seed
# whose reference outputs differ is UNSTABLE: its program prints something
# that varies under the reference itself (a border of a table with holes,
# an address, hash order, GC timing), a generator bug, reported apart from
# FAILED.  Stock may print a variant in a few runs out of a hundred only
# (a dead stack slot that depends on whether an insertion had to rehash),
# which REFRUNS runs miss: before a DIFF is reported the reference (stock)
# runs up to FUZZ_RECHECK (default 4000, 150 with --mutate) more times, for
# 60 s at most, and the seed is RARE, which is no failure, if one of them
# prints exactly what the mode printed.  So a FAILED seed (DIFF or TIMEOUT)
# printed what stock never did.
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
. "$HERE/pool.sh"
REFRUNS=${FUZZ_REFRUNS:-3}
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
    -h|--help) sed -n 2,20p "$0"; exit 0 ;;
    *) echo "fuzz: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
RECHECK=${FUZZ_RECHECK:-$([ -n "$MUT" ] && echo 150 || echo 4000)}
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
    # r0, r1, r2: thr0 with at most N tier-2 registers per class (spilling)
    r[0-9]*) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_T2REGS=${1#r}" ;;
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
  local s=$1 p="$OUT/p$1.lua" m k rare=
  run() { local t=$TMO; [ "$1" = ref ] || t=$((3 * TMO))      # run MODE BIN [TAG]
          (ulimit -S -s 1100; : | env -i PATH="$PATH" $(modeenv "$1") \
            ${MUT:+$([ "$1" != ref ] && echo LUA_JIT_MUTATE=$MUT)} timeout -k 1 "$t" "$2" "$p" \
            > "$OUT/p$s.${3:-$1}" 2>&1; echo "exit=$?" >> "$OUT/p$s.${3:-$1}"); }
  tmo() { grep -q '^exit=\(124\|137\)$' "$OUT/p$s.$1"; }
  timeout 5 "${REF:-$LUA}" "$HERE/$GEN" "$s" "$NST" > "$p" 2>&1 || { echo "GENFAIL $s"; return; }
  run ref "${REF:-$LUA}"
  tmo ref && { echo "DISCARD $s"; return; }
  for k in $(seq 2 "$REFRUNS"); do
    run ref "${REF:-$LUA}" "ref$k"
    tmo "ref$k" && { echo "DISCARD $s"; return; }
    cmp -s "$OUT/p$s.ref" "$OUT/p$s.ref$k" || { echo "UNSTABLE $s ref$k"; return; }
  done
  for m in $MODES; do
    [ -z "$REF" ] && [ "$m" = off ] && continue
    [ "$m" = none ] && continue
    run "$m" "$LUA"
    if ! cmp -s "$OUT/p$s.ref" "$OUT/p$s.$m"; then
      tmo "$m" && { echo "TIMEOUT $s $m"; return; }
      # does the reference print this too, only seldom? (see the header)
      local t0=$SECONDS
      [ -z "$REF" ] || for k in $(seq "$RECHECK"); do
        [ $((SECONDS - t0)) -lt 60 ] || break
        run ref "${REF:-$LUA}" refx
        cmp -s "$OUT/p$s.refx" "$OUT/p$s.$m" && { rare=$m; continue 2; }
      done
      echo "DIFF $s $m"; return
    fi
  done
  [ -z "$rare" ] || { echo "RARE $s $rare"; return; }
  # (t2: does the program run a region with an inlined callee?  stats
  #  only, measured once in thr0; reported as a share of the OK seeds)
  local inl=
  if [ "$GENARG" = t2 ] && [ -z "$MUT" ]; then
    (ulimit -S -s 1100; : | env -i PATH="$PATH" $(modeenv thr0) LUA_JIT_STATS=1 \
      timeout -k 1 $((3 * TMO)) "$LUA" "$p" 2>&1 >/dev/null) |
      grep -q 'inlined: compiled [0-9]*, entries [1-9]' && inl=" inl"
  fi
  rm -f "$OUT"/p$s.*; echo "OK $s$inl"
}
export -f seed1 modeenv; export LUA REF MODES NST TMO OUT HERE GEN GENARG MUT REFRUNS RECHECK
T0=$(date +%s%N)
seq -f 'seed1 %.0f' "$A" "$B" | runjobs > "$OUT/results"
sort -k2 -n "$OUT/results" | grep -v '^OK' | while read -r st s m; do
  echo "$st seed $s ${m:-}  (program $OUT/p$s.lua; outputs $OUT/p$s.{ref,${m:-?}})"
  case $st in DIFF|UNSTABLE|RARE) diff "$OUT/p$s.ref" "$OUT/p$s.$m" | head -6 | sed 's/^/    /' ;; esac
  case $st in
    DISCARD) ;;
    RARE) echo "    (no failure: the reference prints this too, in a few runs of many)" ;;
    UNSTABLE) echo "    (generator bug: the reference prints different outputs from run to run)"
      echo "    rerun: testes-jit/fuzz.sh --seeds $s..$s --lua $LUA ${GENARG:+--gen $GENARG }${REF:+--stock $REF }--mode none" ;;
    *) echo "    rerun: testes-jit/fuzz.sh --seeds $s..$s --lua $LUA ${GENARG:+--gen $GENARG }${REF:+--stock $REF }--mode ${m:-thr0}" ;;
  esac
done
nok=$(grep -c '^OK' "$OUT/results"); nd=$(grep -c '^DISCARD' "$OUT/results")
nu=$(grep -c '^UNSTABLE' "$OUT/results"); nt=$(wc -l < "$OUT/results")
nr=$(grep -c '^RARE' "$OUT/results"); nf=$((nt - nok - nd - nu - nr))
if [ "$GENARG" = t2 ] && [ -z "$MUT" ]; then
  echo "fuzz: $(grep -c '^OK .* inl$' "$OUT/results") of $nok ok programs ran a region with an inlined callee"
fi
printf 'fuzz: seeds %s: %d ok, %d discarded, %d rare, %d UNSTABLE, %d FAILED, %.1fs\n' "$SEEDS" "$nok" "$nd" "$nr" "$nu" "$nf" \
  "$(echo "($(date +%s%N) - $T0)/10^9" | bc -l)"
[ "$nf" = 0 ] && [ "$nu" = 0 ]
