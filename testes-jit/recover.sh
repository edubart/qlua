#!/usr/bin/env bash
# testes-jit/recover.sh [--lua BIN] [-v] -- does a loop come back to its regions when
# something they assumed changes once?  For each kind of assumption and change of
# recover.lua, against the same without the change:
# - how often regions are entered in thousands of runs of the loop, nearly all long
#   after the change.  Far fewer: the loop is in tier 1 for good.  Ten times as
#   often: it leaves the region again and again.
# - where perf works, the instructions of a turn of the loop: more than 1.6 times
#   as many is "slow".
# Those of KNOWN are that way today (JIT_REPORT.md); any other is a failure, and so
# is one of KNOWN that is right by now.  -v: a line for each, with both numbers.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LUA=$HERE/.build/release/lua V=
while [ $# -gt 0 ]; do case "$1" in --lua) LUA=$(realpath "$2"); shift ;; -v) V=1 ;; *) sed -n 2,13p "$0"; exit 2 ;; esac; shift; done
[ -x "$LUA" ] || { echo "recover: no $LUA"; exit 2; }
KNOWN="|assert: back|__index function: back|"
SLOW="|library function in callees: back|library function in callees: own|ipairs: back|argument: back|field load: back|field store: back|upvalue: back|"
entries() { LUA_JIT_STATS=1 timeout 60 "$LUA" "$HERE/recover.lua" "$@" 2>&1 | sed -n 's/.*; entries \([0-9]*\);.*/\1/p'; }
# (on the CPU where it is just now: perf counts wrong when a process changes
# between CPUs of two kinds)
instr() { taskset -c "$(cut -d' ' -f39 /proc/self/stat)" perf stat -x, -e instructions:u timeout 60 "$LUA" "$HERE/recover.lua" "$@" 2>&1 >/dev/null | awk -F, '$1 ~ /^[0-9]+$/ {n += $1} END {print n + 0}'; }
one() {
  local k=$1 c=$2 x y r i0= i1=
  x=$(entries "$k" none 5000) y=$(entries "$k" "$c" 5000)
  if [ -n "$PERF" ]; then
    i0=$(( ($(instr "$k" none 1200) - $(instr "$k" none 200)) / 10000 ))   # (tenths)
    i1=$(( ($(instr "$k" "$c" 1200) - $(instr "$k" "$c" 200)) / 10000 ))
  fi
  r=ok; [ -n "$PERF" ] && [ $((10 * i1)) -gt $((16 * i0)) ] && r=slow
  # (6100 calls: a caller's loop that has the callee inlined enters less)
  [ "$y" -gt $((10 * (x > 6100 ? x : 6100))) ] && r=leaves; [ $((2 * y)) -lt "$x" ] && r=tier1
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$r" "$k" "$c" "$x" "$y" "$i0" "$i1"
}
PERF=; [ "$(perf stat -x, -e instructions:u true 2>&1 | grep -c '^[0-9]')" -gt 0 ] && PERF=1
export -f one entries instr; export LUA HERE PERF
. "$HERE/pool.sh"
out=$("$LUA" "$HERE/recover.lua" | tr '\t' '\n' | tr '\n' '\0' | taskset -c "${GATE_CPUS:-16-31}" xargs -0 -P "$NCPU" -n 2 bash -c 'one "$@"' _ | sort -t$'\t' -k2)
[ -z "$V" ] || printf '%s\n' "$out"
rc=0 n=0
while IFS=$'\t' read -r r k c x y i0 i1; do
  n=$((n + 1)); known=0
  case "$KNOWN" in *"|$k: $c|"*) known=1 ;; esac
  case "$SLOW" in *"|$k: $c|"*) [ $r = slow ] && continue; [ -z "$PERF" ] || known=1 ;; esac
  if [ $r != ok ] && [ $known = 0 ]; then
    echo "FAIL recover: $k, $c: $r ($x entries without the change, $y with it${i0:+; tenths of instructions a turn: $i0, $i1})"; rc=1
  fi
  if [ $r = ok ] && [ $known = 1 ]; then echo "FAIL recover: $k, $c is right now: take it out of the lists"; rc=1; fi
done <<<"$out"
[ $rc = 0 ] && echo "recover: $n changes, all as expected${PERF:+, by instructions too}"
exit $rc
