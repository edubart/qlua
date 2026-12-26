#!/usr/bin/env bash
# testes-jit/fuzz.sh -- differential fuzzing with fuzzgen.lua programs.
#   fuzz.sh [--seeds A..B] [--n NSTMTS] [--lua BIN] [--mode thr0,exit,t7] [--gen t2]
#   (modes: off def thr0 exit; tN = threshold N; rN, fN, see modeenv; force: fN
#    with a new N)
#   (--gen t2: fuzzgen_t2.lua, numeric-loop programs aimed at tier 2;
#    --gen str: fuzzgen_str.lua, string runtime, best with --stock)
#   --stock [BIN]: the reference run uses stock Lua (default
#    bench/.build/lua-stock) and the modes default to off,def,thr0,exit,
#    so runtime changes that affect every mode of LUA are caught too
#   --strip: the programs run without debug information (strip.lua), in both
#   --mode none: only the reference runs (stability check of a generator)
# Each seed: generate (reference binary), run the reference under
# 'timeout 5' and each mode under 'timeout 15' (a seed near the limit must
# not fail a mode by load alone; a hang still does); outputs+exit status
# must match.  Reference timeout => the seed is discarded.  Seeds run in
# parallel.  Default seeds 1..200.
# Stability filter: the reference runs REFRUNS times (default 3; stock Lua
# draws a new string-hash seed, ASLR layout and time per process), since a
# program may print something that varies under stock itself (a dead stack
# slot that depends on whether an insertion had to rehash, a border of a
# table with holes).  Before a DIFF is reported, stock runs up to
# FUZZ_RECHECK (default 4000) more times, for 60 s at
# most, and the seed is RARE, which is no failure, if one of them prints
# exactly what the mode printed.  A seed whose first reference runs differ
# goes the same way: RARE if stock prints what each mode prints, else DIFF.
# So a FAILED seed (DIFF or TIMEOUT) printed what stock never did (or its
# program prints an address or the time: a generator bug).  UNSTABLE is left
# for runs without stock or with '--mode none', where nothing is compared.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LUA=$HERE/.build/check/lua   # (release + the self-check of regions, rN)
REF=
MODES=
STOCKDEF=$(cd "$HERE/.." && pwd)/bench/.build/lua-stock
SEEDS=1..200
NST=40
GEN=fuzzgen.lua
GENARG=
TMO=5
STRIP=
OUTDIR=
. "$HERE/pool.sh"
REFRUNS=${FUZZ_REFRUNS:-3}
while [ $# -gt 0 ]; do
  case "$1" in
    --seeds) SEEDS=$2; shift ;;
    --n) NST=$2; shift ;;
    --gen) GEN=fuzzgen_$2.lua; GENARG=$2; shift ;;
    --out) OUTDIR=$2; shift ;;
    --lua) LUA=$(realpath "$2"); shift ;;
    --stock) if [ $# -gt 1 ] && [ -x "$2" ] && [ ! -d "$2" ]; then REF=$(realpath "$2"); shift; else REF=$STOCKDEF; fi ;;
    --mode|-m) MODES=${2//,/ }; shift ;;
    --strip) STRIP=$HERE/strip.lua ;;
    -h|--help) sed -n 2,28p "$0"; exit 0 ;;
    *) echo "fuzz: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
RECHECK=${FUZZ_RECHECK:-4000}
[ -x "$LUA" ] || { echo "fuzz: no binary $LUA (run testes-jit/check.sh first, or --lua BIN)"; exit 2; }
[ -z "$REF" ] || [ -x "$REF" ] || { echo "fuzz: no stock binary $REF (run bench/build-engines.sh)"; exit 2; }
[ -n "$MODES" ] || { [ -n "$REF" ] && MODES="off def thr0 exit" || MODES="thr0 exit"; }
MODES=$(forceseeds $MODES)
A=${SEEDS%..*}; B=${SEEDS#*..}
OUT=${OUTDIR:-$HERE/.build/fuzz${GENARG:+-$GENARG}}; rm -rf "$OUT"; mkdir -p "$OUT"
modeenv() {
  case "$1" in
    off|ref)  echo "LUA_JIT=0" ;;
    def)  echo "LUA_JIT=1 LUA_JIT_THRESHOLD=64" ;;
    thr0) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0" ;;
    exit) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit" ;;
    virt) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_VIRTUAL=1" ;;
    t[0-9]*) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=${1#t}" ;;   # t1, t7: threshold N
    # r0, r1, r2: thr0 with at most N tier-2 registers per class (spilling;
    # only builds with lua_assert or LUAJ_T2CHECK)
    r[0-9]*) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_T2REGS=${1#r}" ;;
    # fN: checks of regions fail on purpose, by the seed N (the same builds)
    f[0-9]*) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_FORCE=${1#f}" ;;
    all-*) echo "$(modeenv "${1#all-}") LUA_JIT_VAL=2" ;;  # (the value compiler takes all loops)
    new-*) echo "$(modeenv "${1#new-}") LUA_JIT_VAL=3" ;;  # (nothing else does)
    *) return 1 ;;
  esac
}
seed1() {      # seed -> prints one result line
  local s=$1 p="$OUT/p$1.lua" m k rare=
  run() { local t=$TMO; [ "$1" = ref ] || t=$((3 * TMO))      # run MODE BIN [TAG]
          (ulimit -S -s 1100; : | env -i PATH="$PATH" $(modeenv "$1") \
            timeout -k 1 "$t" \
            bash -c 'exec -a lua "$0" "$@"' "$2" $STRIP "$p" \
            > "$OUT/p$s.${3:-$1}" 2>&1; echo "exit=$?" >> "$OUT/p$s.${3:-$1}")
          # (dead slots may differ from stock's, see JIT_REPORT.md: seeds that
          # nobody has seen before are compared without them)
          [ -z "${FUZZ_NOTEMPS:-}" ] || sed -i -E 's/\(temporary\)=("[^"]*"|[^ ,]*)//g' "$OUT/p$s.${3:-$1}"; }
  tmo() { grep -q '^exit=\(124\|137\)$' "$OUT/p$s.$1"; }
  timeout 5 "${REF:-$LUA}" "$HERE/$GEN" "$s" "$NST" > "$p" 2>&1 || { echo "GENFAIL $s"; return; }
  run ref "${REF:-$LUA}"
  tmo ref && { echo "DISCARD $s"; return; }
  for k in $(seq 2 "$REFRUNS"); do
    run ref "${REF:-$LUA}" "ref$k"
    tmo "ref$k" && { echo "DISCARD $s"; return; }
    cmp -s "$OUT/p$s.ref" "$OUT/p$s.ref$k" && continue
    # the reference varies: each mode must still print what it prints at times
    { [ -z "$REF" ] || [ "$MODES" = none ]; } && { echo "UNSTABLE $s ref$k"; return; }
    rare=ref$k; break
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
  if [ "$GENARG" = t2 ]; then
    (ulimit -S -s 1100; : | env -i PATH="$PATH" $(modeenv thr0) LUA_JIT_STATS=1 \
      timeout -k 1 $((3 * TMO)) "$LUA" "$p" 2>&1 >/dev/null) |
      grep -q 'inlined: compiled [0-9]*, entries [1-9]' && inl=" inl"
  fi
  rm -f "$OUT"/p$s.*; echo "OK $s$inl"
}
export -f seed1 modeenv; export LUA REF MODES NST TMO OUT HERE GEN GENARG STRIP REFRUNS RECHECK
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
if [ "$GENARG" = t2 ]; then
  echo "fuzz: $(grep -c '^OK .* inl$' "$OUT/results") of $nok ok programs ran a region with an inlined callee"
fi
printf 'fuzz: seeds %s: %d ok, %d discarded, %d rare, %d UNSTABLE, %d FAILED, %.1fs\n' "$SEEDS" "$nok" "$nd" "$nr" "$nu" "$nf" \
  "$(echo "($(date +%s%N) - $T0)/10^9" | bc -l)"
# (every seed has a result, and not all programs were discarded)
[ "$nt" = $((B - A + 1)) ] && [ "$nok" -gt 0 ] || { echo "fuzz: FAILED, $nt results for seeds $SEEDS, $nok ok"; exit 1; }
[ "$nf" = 0 ] && [ "$nu" = 0 ]
