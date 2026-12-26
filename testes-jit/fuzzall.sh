#!/usr/bin/env bash
# testes-jit/fuzzall.sh [--lua BIN] [--stock BIN] [--mode M,...] [--out DIR] [SECONDS]
# A few new programs of every generator within a time limit (default 60 s): three of
# each at a time, all generators at once, one per CPU of GATE_CPUS, in random order and
# again until the time is up.  Many generators find more than many programs of one.
# BIN is a build with the self-check of regions (default .build/check/lua).  A program
# that fails is run again alone, as in soak.sh; exit status 1 if one fails twice (ONCE:
# it did not).
set -u; export FUZZ_NOTEMPS=1 FUZZ_REFRUNS=1 FUZZ_RECHECK=${FUZZ_RECHECK:-300} J=1
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LUA=$HERE/.build/check/lua STOCK=$HERE/../bench/.build/lua-stock MODES=thr0,r1 O=$HERE/.build/fuzzall SECS=60
while [ $# -gt 0 ]; do
  case $1 in
    --lua) LUA=$(realpath "$2"); shift ;;
    --stock) STOCK=$(realpath "$2"); shift ;;
    --mode) MODES=$2; shift ;;
    --out) O=$2; shift ;;
    [0-9]*) SECS=$1 ;;
    *) sed -n 2,8p "$0"; exit 2 ;;
  esac
  shift
done
[ -x "$LUA" ] && [ -x "$STOCK" ] || { echo "fuzzall: no $LUA or $STOCK"; exit 2; }
. "$HERE/pool.sh"
rm -rf "$O"; mkdir -p "$O"; export HERE LUA STOCK MODES O
END=$(($(date +%s) + SECS)); export END
batch() {      # GENERATOR FIRSTSEED: prints "ok N GENERATOR", or what failed
  local g=() o=$O/$1-$2 s i rc n nd
  [ "$(date +%s)" -lt "$END" ] || return 0
  [ "$1" = general ] || g=(--gen "$1")
  g+=(--lua "$LUA" --stock "$STOCK" --mode "$MODES")
  "$HERE/fuzz.sh" "${g[@]}" --seeds "$2..$(($2 + 2))" --out "$o" > "$o.log" 2>&1; rc=$?
  read -r n nd <<< "$(sed -nE 's/^fuzz: seeds [^:]*: ([0-9]+) ok, ([0-9]+) discarded.*/\1 \2/p' "$o.log")"
  echo "ok ${n:-0} $1"
  s=$(sed -nE 's/^(DIFF|TIMEOUT|GENFAIL) seed ([0-9]+).*/\2/p' "$o.log" | sort -u)
  # (it failed without naming a program, which three discarded ones may do)
  [ $rc = 0 ] || [ -n "$s" ] || [ "${nd:-0}" = 3 ] || echo "FAILED (see $o.log)"
  for i in $s; do
    "$HERE/fuzz.sh" "${g[@]}" --seeds "$i..$i" --out "$o-$i" > "$o-$i.log" 2>&1 ||
      { echo "FAILED testes-jit/fuzz.sh ${g[*]} --seeds $i..$i"; continue; }
    echo "ONCE testes-jit/fuzz.sh ${g[*]} --seeds $i..$i (see $o.log)"
  done
}
export -f batch
GENS="general $(cd "$HERE" && ls fuzzgen_*.lua | sed 's/fuzzgen_//; s/\.lua//')"
for _ in $(seq 50); do for g in $(shuf -e $GENS); do echo "$g $((RANDOM * 32768 + RANDOM + 100000))"; done; done |
  taskset -c "$CPUS" xargs -P "$NCPU" -L 1 bash -c 'batch "$@"' _ > "$O/results"
grep -E '^(FAILED|ONCE)' "$O/results"
bad=$(grep -c '^FAILED' "$O/results")
awk -v b="$bad" '$1 == "ok" { n += $2; if ($2 > 0) g[$3] } END {
  printf "fuzzall: %d programs of %d generators, %d failed\n", n, length(g), b; exit !(b == 0 && n > 0) }' "$O/results"
