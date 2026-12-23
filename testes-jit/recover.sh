#!/usr/bin/env bash
# testes-jit/recover.sh [--lua BIN] [-v] -- does a loop come back to its regions when
# something they assumed changes once?  For each kind of assumption and change of
# recover.lua: how often regions are entered in thousands of runs of the loop, nearly
# all long after the change, against the same without it.  Far fewer: the loop is in
# tier 1 for good.  Many times more: it leaves the region again and again (a few times
# more: it goes from an older version to a newer one).  Those of KNOWN do not recover
# (JIT_REPORT.md); any other is a failure, and so is one of KNOWN that does.
# -v: a line for each, with the instructions per turn of the loop (needs perf).
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LUA=$HERE/.build/release/lua V=
while [ $# -gt 0 ]; do case "$1" in --lua) LUA=$(realpath "$2"); shift ;; -v) V=1 ;; *) sed -n 2,9p "$0"; exit 2 ;; esac; shift; done
[ -x "$LUA" ] || { echo "recover: no $LUA"; exit 2; }
KNOWN="|assert: back|global: back|__index function: back|library function in callees: back|library function in callees: own|Lua function: back|Lua function: other|method: back|method: other|upvalue of a callee: type|"
entries() { LUA_JIT_STATS=1 timeout 60 "$LUA" "$HERE/recover.lua" "$@" 2>&1 | sed -n 's/.*; entries \([0-9]*\);.*/\1/p'; }
instr() { perf stat -x, -e instructions:u timeout 60 "$LUA" "$HERE/recover.lua" "$@" 2>&1 >/dev/null | awk -F, '$1 ~ /^[0-9]+$/ {n += $1} END {print n}'; }
one() {
  local k=$1 c=$2 x y r i0 i1
  x=$(entries "$k" none 5000) y=$(entries "$k" "$c" 5000)
  r=ok; [ $((2 * y)) -lt "$x" ] && r=tier1; [ "$y" -gt $((10 * x)) ] && r=leaves
  i0= i1=
  if [ -n "$V" ]; then
    i0=$(( ($(instr "$k" none 1200) - $(instr "$k" none 200)) / 100000 ))
    i1=$(( ($(instr "$k" "$c" 1200) - $(instr "$k" "$c" 200)) / 100000 ))
  fi
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$r" "$k" "$c" "$x" "$y" "$i0" "$i1"
}
export -f one entries instr; export LUA V HERE
. "$HERE/pool.sh"
out=$("$LUA" "$HERE/recover.lua" | tr '\t' '\n' | tr '\n' '\0' | taskset -c "${GATE_CPUS:-16-31}" xargs -0 -P "$NCPU" -n 2 bash -c 'one "$@"' _ | sort -t$'\t' -k2)
[ -z "$V" ] || printf '%s\n' "$out"
rc=0 n=0
while IFS=$'\t' read -r r k c x y _; do
  n=$((n + 1)); known=0
  case "$KNOWN" in *"|$k: $c|"*) known=1 ;; esac
  if [ $r != ok ] && [ $known = 0 ]; then echo "FAIL recover: $k, $c: $r ($x entries without the change, $y with it)"; rc=1; fi
  if [ $r = ok ] && [ $known = 1 ]; then echo "FAIL recover: $k, $c recovers now: take it out of KNOWN"; rc=1; fi
done <<<"$out"
[ $rc = 0 ] && echo "recover: $n changes, all as expected"
exit $rc
