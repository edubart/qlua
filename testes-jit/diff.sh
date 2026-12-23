#!/usr/bin/env bash
# testes-jit/diff.sh -- differential test: every cases/*.lua runs with LUA_JIT=0
# (reference) and in each JIT mode of the SAME binary; stdout+stderr+exit
# status must be identical.  All runs in parallel, each under 'timeout 30'.
#   diff.sh [--lua BIN] [--mode dflt,def,thr0,exit] [--out DIR] [CASE ...]    (CASE: name or path)
# A case that dies of a signal or a sanitizer in any mode fails, unless it says
# "-- may crash".  Run by check.sh.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LUA=$HERE/.build/release/lua
MODES="dflt def thr0 exit"
TMO=${DIFF_TIMEOUT:-30}   # only for hangs: some cases take 5 s on a busy machine
. "$HERE/pool.sh"
OUT=$HERE/.build/diff
CASES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --lua) LUA=$(realpath "$2"); shift ;;
    --mode|-m) MODES=${2//,/ }; shift ;;
    --out) OUT=$(realpath -m "$2"); shift ;;
    -h|--help) sed -n 2,7p "$0"; exit 0 ;;
    *) c=${1##*/}; CASES+=("$HERE/cases/${c%.lua}.lua") ;;
  esac
  shift
done
[ -x "$LUA" ] || { echo "diff: no binary $LUA (run testes-jit/check.sh first, or --lua BIN)"; exit 2; }
[ ${#CASES[@]} = 0 ] && CASES=($(ls "$HERE"/cases/*.lua | grep -v '/_'))
rm -rf "$OUT"; mkdir -p "$OUT"
modeenv() {
  case "$1" in
    off)  echo "LUA_JIT=0" ;;
    dflt) echo "LUA_JIT=1" ;;
    def)  echo "LUA_JIT=1 LUA_JIT_THRESHOLD=64" ;;
    thr0) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0" ;;
    tier1) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_TIER=1" ;;
    exit) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit" ;;
    *) echo "diff: unknown mode $1" >&2; return 1 ;;
  esac
}
run1() {       # mode casefile -> $OUT/<case>.<mode>
  local m=$1 f=$2 n; n=$(basename "$f" .lua)
  (cd "$HERE/cases" && ulimit -S -s 1100 && : | env -i PATH="$PATH" \
     ASAN_OPTIONS=detect_leaks=0:allocator_may_return_null=1 $(modeenv "$m") \
     timeout -k 2 "$TMO" "$LUA" "$n.lua" > "$OUT/$n.$m" 2>&1; echo "exit=$?" >> "$OUT/$n.$m")
  sed -i 's/^==[0-9]*==/==PID==/' "$OUT/$n.$m"   # (asan reports)
}
export -f run1 modeenv; export LUA TMO OUT HERE
T0=$(date +%s%N)
for f in "${CASES[@]}"; do for m in off $MODES; do echo "run1 $m $f"; done; done |
  runjobs "${OUT##*/}"
fail=0; n=0
for f in "${CASES[@]}"; do
  c=$(basename "$f" .lua); n=$((n+1))
  if grep -q '^exit=\(124\|137\)$' "$OUT/$c.off"; then echo "TIMEOUT(ref): $c"; fail=$((fail+1)); continue; fi
  # (stock's own assertion about such a case: this build has no reference)
  grep -q '^-- may crash' "$f" && grep -q 'Assertion' "$OUT/$c.off" && continue
  # two equal crashes are no pass: death by a signal, a failed C assertion or
  # a sanitizer's report fails the case, unless it says '-- may crash'
  for m in off $MODES; do
    grep -q '^-- may crash' "$f" && break
    grep -q '^exit=\(124\|137\)$' "$OUT/$c.$m" && continue
    if grep -qE '^exit=(12[89]|1[3-9][0-9]|2[0-9][0-9])$|ERROR: [A-Za-z]*Sanitizer|: runtime error: ' "$OUT/$c.$m"; then
      fail=$((fail+1)); echo "CRASH: $c [$m]"
      grep -aE 'Sanitizer|runtime error|ssertion' "$OUT/$c.$m" | head -3 | sed 's/^/    /'
    fi
  done
  for m in $MODES; do
    if ! cmp -s "$OUT/$c.off" "$OUT/$c.$m"; then
      fail=$((fail+1))
      grep -q '^exit=\(124\|137\)$' "$OUT/$c.$m" && echo "TIMEOUT: $c [$m]" || echo "DIFF: $c [$m]"
      diff "$OUT/$c.off" "$OUT/$c.$m" | head -8 | sed 's/^/    /'
      echo "    rerun: testes-jit/diff.sh --lua $LUA --mode $m $c   (outputs: $OUT/$c.{off,$m})"
    fi
  done
done
printf 'diff: %d cases x (off + %s): %s, %.1fs\n' "$n" "$MODES" \
  "$([ $fail = 0 ] && echo "ALL SAME" || echo "$fail FAILED")" "$(echo "($(date +%s%N) - $T0)/10^9" | bc -l)"
[ $fail = 0 ]
