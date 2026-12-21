#!/usr/bin/env bash
# testes-jit/check.sh -- the JIT's test entry point (see README.md).
#   check.sh          quick (~30 s): release + ltests builds, upstream suite
#                     per file x off/thr0/exit, stencil verifiers, allocator test,
#                     asynchronous hooks (asynchook.c), dumped-code verifier,
#                     differential cases (release and ltests binaries, and
#                     stock), small fuzz batches of every generator against
#                     stock
#   check.sh --full   (~3 min): adds the asan and hardstack builds, the cases
#                     under asan, the allocator test under asan+ubsan, large
#                     fuzz batches and mutation testing (mutate.sh)
# Every process runs under 'timeout'; steps run one after another on
# GATE_CPUS (default 16-31).  One line per step, logs in .build/check/;
# exit status 1 if any step failed.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SRC=$(cd "$HERE/.." && pwd)
FULL=0
case "${1:-}" in
  "") ;;
  --full) FULL=1 ;;
  *) sed -n 2,13p "$0"; exit 2 ;;
esac
export GATE_CPUS=${GATE_CPUS:-16-31}
LOG=$HERE/.build/check; rm -rf "$LOG"; mkdir -p "$LOG"
REL=$HERE/.build/release
STOCK=$SRC/bench/.build/lua-stock
T0=$(date +%s%N); FAILS=0; N=0

# step NAME TIMEOUT CMD...: run CMD (log in $LOG/NAME.log), print one line;
# a shell function given as CMD puts its commands under 'timeout $STMO'
step() {
  local name=$1 t0 rc st; STMO=$2; shift 2
  t0=$(date +%s%N)
  if [ "$(type -t "$1")" = function ]; then "$@"; else timeout -k 5 "$STMO" "$@"; fi \
    > "$LOG/$name.log" 2>&1; rc=$?
  case $rc in 0) st=PASS ;; 124|137) st=TIMEOUT ;; *) st=FAIL ;; esac
  N=$((N + 1))
  printf '%-7s %-12s %6.1fs  %s\n' "$st" "$name" "$(( ($(date +%s%N) - t0) / 1000000 ))e-3" \
    "$(grep -v '^\s*$' "$LOG/$name.log" | tail -n 1 | cut -c1-90)"
  if [ $st != PASS ]; then
    FAILS=$((FAILS + 1))
    grep -E 'FAIL|DIFF|TIMEOUT|ERROR|error' "$LOG/$name.log" | head -n 12 | sed 's/^/        /'
    echo "        (log: $LOG/$name.log)"
  fi
}

rpalloc() {    # NAME SEEDS STRIDE CFLAGS...: build testes-jit/rpalloctest.c (srpmalloc
  local b=$HERE/.build/rpalloctest-$1 seeds=$2 st=$3 s p rc=0 pids=; shift 3  # on its own)
  timeout 60 gcc -std=gnu99 -Wall -Wno-alloc-size-larger-than -g -I"$SRC" "$@" \
    -o "$b" "$HERE/rpalloctest.c" || return 1
  for s in $seeds; do  # 3 s per seed, in parallel
    taskset -c "$GATE_CPUS" timeout -k 5 "$STMO" "$b" "$s" 3 "$st" > "$b.$s.log" 2>&1 & pids="$pids $!"
  done
  for p in $pids; do wait "$p" || rc=1; done
  for s in $seeds; do echo "== seed $s"; cat "$b.$s.log"; done
  return $rc
}

asynchook() {  # hooks set asynchronously (asynchook.c): every mode prints what LUA_JIT=0 prints
  local o=$HERE/.build/asynchook m rc=0
  rm -rf "$o"; mkdir -p "$o"
  timeout 60 gcc -O1 -std=gnu99 -DLUA_USE_LINUX -I"$REL" "$HERE/asynchook.c" "$REL/liblua.a" \
    -lm -ldl -o "$REL/asynchook" || return 1
  for m in off def thr0 exit; do
    env -i $(case $m in off) echo LUA_JIT=0 ;; def) echo LUA_JIT=1 ;;
               thr0) echo LUA_JIT_THRESHOLD=0 ;; exit) echo LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit ;; esac) \
      taskset -c "$GATE_CPUS" timeout -k 2 20 "$REL/asynchook" "$HERE/asynchook.lua" > "$o/$m" 2>&1 ||
      { echo "asynchook: mode $m failed (exit $?): $(tail -n 1 "$o/$m")"; rc=1; }
    [ $m = off ] || cmp -s "$o/off" "$o/$m" ||
      { echo "asynchook: DIFF off vs $m"; diff "$o/off" "$o/$m" | head -8; rc=1; }
  done
  [ $rc = 0 ] && echo "asynchook: $(wc -l < "$o/off") lines, off def thr0 exit agree"
  return $rc
}

dumpcheck() {  # the code compiled for every core and ext benchmark (dumpcheck.lua)
  local d=$HERE/.build/dump; rm -rf "$d"; mkdir -p "$d"
  ls "$SRC"/bench/*.lua "$SRC"/bench/held/*.lua | taskset -c "$GATE_CPUS" xargs -P 16 -I{} \
    env -i LUA_JIT_DUMP="$d" timeout 30 "$REL/lua" {} > /dev/null &&
  timeout -k 5 "$STMO" "$REL/lua" "$HERE/dumpcheck.lua" "$d"
}

fuzz() {       # GEN SEEDS [MODES]: fuzz.sh against stock with the release binary
               # (the reference runs 3 times: a seed whose stock outputs differ
               # is UNSTABLE, a generator bug; FAILED is an engine difference)
  local g=() m=()
  [ "$1" != general ] && g=(--gen "$1")
  [ -n "${3:-}" ] && m=(--mode "$3")
  timeout -k 5 "$STMO" "$HERE/fuzz.sh" "${g[@]}" --seeds "$2" --lua "$REL/lua" --stock "$STOCK" "${m[@]}"
}

if [ $FULL = 1 ]; then step gate 600 "$HERE/gate.sh" --full
else step gate 300 "$HERE/gate.sh"; fi
if [ ! -x "$REL/lua" ]; then
  echo "check: no release build, remaining steps skipped"; FAILS=$((FAILS + 1))
else
  [ -x "$STOCK" ] || { echo "check: building the stock binary (bench/build-engines.sh)";
                       timeout 300 "$SRC/bench/build-engines.sh" > "$LOG/stock-build.log" 2>&1; }
  step rpalloc 60 rpalloc plain "1 2" 1 -O2
  [ $FULL = 1 ] && ASAN_OPTIONS=detect_leaks=0 step rpalloc-san 120 rpalloc san 3 8 -O1 \
    -fno-omit-frame-pointer -fsanitize=address,undefined -fno-sanitize-recover=undefined
  step asynchook 120 asynchook
  step dumpcheck 120 dumpcheck
  step diff 120 "$HERE/diff.sh" --lua "$REL/lua"
  [ -x "$HERE/.build/ltests/lua" ] &&   # lua_assert on; T (external strings, ...)
    step diff-ltests 120 "$HERE/diff.sh" --lua "$HERE/.build/ltests/lua"
  [ $FULL = 1 ] && [ -x "$HERE/.build/asan/lua" ] &&
    ASAN_OPTIONS=detect_leaks=0:allocator_may_return_null=1 DIFF_TIMEOUT=60 \
    step diff-asan 300 "$HERE/diff.sh" --lua "$HERE/.build/asan/lua"
  step stockdiff 120 "$HERE/stockdiff.sh" --lua "$REL/lua" --stock "$STOCK"
  step decide 60 "$HERE/decide.sh" --lua "$REL/lua"
  if [ $FULL = 1 ]; then
    step fuzz-general 300 fuzz general 1..3000
    step fuzz-t2 300 fuzz t2 1..5000 off,def,thr0,exit,t1,t7,r0,r1,r2
    step fuzz-call 300 fuzz call 1..3000
    step fuzz-table 300 fuzz table 1..3000
    step fuzz-str 300 fuzz str 1..2000
    step fuzz-spec 300 fuzz spec 1..3000 off,def,thr0,exit,spec0,specs1,specs7,specx
    step mutate 600 "$HERE/mutate.sh"
  else
    for g in general t2 call table; do step "fuzz-$g" 120 fuzz "$g" 1..500; done
    step fuzz-str 120 fuzz str 1..200
    step fuzz-spec 120 fuzz spec 1..500 off,def,thr0,exit,spec0,specs1,specs7,specx
  fi
fi
printf 'check%s: %s (%d steps, %.1fs)\n' "$([ $FULL = 1 ] && echo ' --full')" \
  "$([ $FAILS = 0 ] && echo "ALL PASS" || echo "$FAILS FAILED")" "$N" \
  "$(( ($(date +%s%N) - T0) / 1000000 ))e-3"
[ $FAILS = 0 ]
