#!/usr/bin/env bash
# testes-jit/check.sh -- the JIT's test entry point (see README.md).
#   check.sh          quick: release + ltests builds, upstream suite
#                     per file x off/thr0/exit, stencil verifiers, allocator test,
#                     asynchronous hooks (asynchook.c), dumped-code verifier,
#                     the Lua tests against stock and in the ltests build
#                     (run.sh), pinned JIT decisions (decide.sh), regions
#                     after a change (recover.sh), small
#                     fuzz batches of every generator against stock
#   check.sh --full   adds the asan and hardstack builds, the Lua tests
#                     under asan, the allocator test under asan+ubsan, large
#                     fuzz batches and mutation testing (mutate.sh).  The
#                     batches have other seeds in every run (the last line says
#                     from where; FUZZ_BASE=N in the environment repeats one)
#   check.sh --light  under a minute, for CC=clang between two full checks:
#                     cases, Lua tests, dumped code and a few fuzz seeds
# Every process runs under 'timeout'.  gate.sh first builds the binaries, then
# all steps run at the same time, their jobs sharing one CPU each of GATE_CPUS
# (default 16-31; pool.sh).  One line per step as it ends, logs in
# .build/check/; exit status 1 if any step failed.
# CC=clang in the environment: the same with clang.  NOFUZZ=1:
# a minute of all generators (fuzzall.sh) in place of a batch of each.
set -u
export CC=${CC:-gcc}
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SRC=$(cd "$HERE/.." && pwd)
FULL=0 LIGHT=0
case "${1:-}" in
  "") ;;
  --full) FULL=1 ;;
  --light) LIGHT=1 ;;
  *) sed -n 2,21p "$0"; exit 2 ;;
esac
export GATE_CPUS=${GATE_CPUS:-16-31}
. "$HERE/pool.sh"
LOG=$HERE/.build/check; rm -rf "$LOG"; mkdir -p "$LOG"
REL=$HERE/.build/release
STOCK=$SRC/bench/.build/lua-stock
if [ "$CC" != gcc ]; then  # (the order in which C evaluates arguments shows)
  STOCK=$HERE/.build/stock-${CC##*/}/lua
  [ -x "$STOCK" ] || { d=$(dirname "$STOCK"); mkdir -p "$d"
    git -C "$SRC" archive "$(sed -n 's/^STOCK_COMMIT=//p' "$SRC/bench/build-engines.sh")" | tar -x -C "$d"
    make -C "$d" -j "$NCPU" "CC=$CC" CWARNGCC= lua > "$LOG/stock-build.log" 2>&1; }
fi
T0=$(date +%s%N); STMO=${STEP_TIMEOUT:-$((FULL ? 3600 : 300))}

# step NAME CMD...: run CMD in the background under 'timeout $STMO' (a limit for
# hangs; the time includes waiting for the other steps' jobs: STEP_TIMEOUT=900 on
# a busy machine), its log in
# $LOG/NAME.log, then print one line and add it to $LOG/steps
step() {
  local name=$1; shift
  case ${NOFUZZ:+$name} in fuzz-*|corohost|strip|strip-force) return ;; esac
  { local rc st out t0=$(date +%s%N)
    timeout -k 5 "$STMO" bash -c '"$@"' _ "$@" > "$LOG/$name.log" 2>&1; rc=$?
    case $rc in 0) st=PASS ;; 124|137) st=TIMEOUT ;; *) st=FAIL ;; esac
    out=$(printf '%-7s %-12s %6.1fs  %s' "$st" "$name" "$(( ($(date +%s%N) - t0) / 1000000 ))e-3" \
      "$(grep -v '^\s*$' "$LOG/$name.log" | tail -n 1 | cut -c1-90)")
    [ $st = PASS ] || out+=$'\n'$(
      grep -E 'FAIL|DIFF|TIMEOUT|ERROR|error' "$LOG/$name.log" | head -n 12 | sed 's/^/        /'
      echo "        (log: $LOG/$name.log)")
    echo "$out"   # in one piece: other steps print too
    echo "$st $name" >> "$LOG/steps"
  } &
  N=$((N + 1))
}
N=0

rpalloc() {    # NAME SEEDS CFLAGS...: build testes-jit/rpalloctest.c (lrpalloc.c on its own)
  local b=$HERE/.build/rpalloctest-$1 seeds=$2 s p rc=0 pids=; shift 2
  timeout 60 $CC -std=gnu99 -Wall -Wno-alloc-size-larger-than -g -I"$SRC" "$@" \
    -o "$b" "$HERE/rpalloctest.c" "$REL/liblua.a" -lm -ldl || return 1
  for s in $seeds; do  # 3 s per seed, in parallel
    pooljob taskset -c "$GATE_CPUS" timeout -k 5 60 "$b" "$s" 3 > "$b.$s.log" 2>&1 & pids="$pids $!"
  done
  for p in $pids; do wait "$p" || rc=1; done
  for s in $seeds; do echo "== seed $s"; cat "$b.$s.log"; done
  return $rc
}

asynchook() {  # hooks set asynchronously (asynchook.c): every mode prints what LUA_JIT=0 prints
  local o=$HERE/.build/asynchook m e rc=0
  rm -rf "$o"; mkdir -p "$o"
  timeout 60 $CC -O1 -std=gnu99 -DLUA_USE_LINUX -I"$REL" "$HERE/asynchook.c" "$REL/liblua.a" \
    -lm -ldl -o "$REL/asynchook" || return 1
  for m in off def thr0 exit; do
    case $m in off) e=LUA_JIT=0 ;; def) e=LUA_JIT_THRESHOLD=64 ;;
      thr0) e=LUA_JIT_THRESHOLD=0 ;; exit) e="LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit" ;; esac
    [ "$(env -i $e taskset -c "$GATE_CPUS" timeout -k 2 60 "$REL/asynchook" "$HERE/hookstate.lua" \
         2>/dev/null)" = $'bad\t0\tnil\tnil' ] || { echo "asynchook: DIFF hookstate.lua $m"; rc=1; }
    env -i $e taskset -c "$GATE_CPUS" timeout -k 2 20 "$REL/asynchook" "$HERE/asynchook.lua" > "$o/$m" 2>&1 ||
      { echo "asynchook: mode $m failed (exit $?): $(tail -n 1 "$o/$m")"; rc=1; }
    [ $m = off ] || cmp -s "$o/off" "$o/$m" ||
      { echo "asynchook: DIFF off vs $m"; diff "$o/off" "$o/$m" | head -8; rc=1; }
  done
  [ $rc = 0 ] && echo "asynchook: $(wc -l < "$o/off") lines, off def thr0 exit agree"
  return $rc
}

dumpcheck() {  # the code compiled for the benchmarks and for suite/programs (dumpcheck.lua)
  local d=$HERE/.build/dump; rm -rf "$d"; mkdir -p "$d"
  printf 'dump1 %s\n' "$SRC"/bench/programs/*.lua "$HERE"/suite/programs/*.lua | runjobs dumpcheck > /dev/null &&
  pooljob timeout -k 5 60 "$REL/lua" "$HERE/dumpcheck.lua" "$d"
}
dump1() { cd "$(dirname "$1")" && env -i LUA_JIT_THRESHOLD=64 LUA_JIT_DUMP="$HERE/.build/dump" timeout 30 "$REL/lua" "$1"; }

fuzz() {       # GEN SEEDS [MODES]: fuzz.sh against stock with the release binary
               # that checks its regions (ljit_v_test.c)
               # (FAILED: a mode printed what stock never does)
  local g=() m=()
  [ "$1" != general ] && g=(--gen "$1")
  [ -n "${3:-}" ] && m=(--mode "$3")
  "$HERE/fuzz.sh" "${g[@]}" --seeds "$2" --lua "$HERE/.build/check/lua" --stock "$STOCK" "${m[@]}" "${@:4}"
}
nodebug() {    # SEEDS MODES GEN...: the same without debug information
  local g rc=0
  for g in "${@:3}"; do fuzz "$g" "$1" "$2" --strip --out "$HERE/.build/fuzz-strip-$g" || rc=1; done
  return $rc
}
force() {      # NAME SEEDS MODES [OPTION]: every generator, with checks of regions
               # that fail on purpose (LUA_JIT_FORCE; mode 'force': a new seed)
  local g d=$HERE/.build/$1 rc=0 p=; rm -rf "$d"; mkdir -p "$d"
  for g in $(cd "$HERE" && ls fuzzgen*.lua | sed 's/^fuzzgen_*//; s/\.lua$//; s/^$/general/'); do
    FUZZ_NOTEMPS=1 fuzz "$g" "$2" "$3" --out "$d/$g" "${@:4}" > "$d/$g.log" 2>&1 & p="$p $!"
  done
  for p in $p; do wait "$p" || rc=1; done
  cat "$d"/*.log
  awk '/^fuzz: seeds/ { n++; ok += $4; f += $(NF - 2) } END { print n " generators: " ok " ok, " f " FAILED" }' "$d"/*.log
  return $rc
}

corohost() {   # SEEDS: the programs of fuzzgen_coro.lua in a host (corohost.c), whose
               # C functions they call; the reference is LUA_JIT=0
  local d=$HERE/.build/check h=$HERE/.build/corohost
  timeout 60 $CC -O1 -std=gnu99 -DLUA_USE_LINUX -I"$d" "$HERE/corohost.c" "$d/liblua.a" \
    -lm -ldl -Wl,-E -o "$h" &&
  "$HERE/fuzz.sh" --gen coro --seeds "$1" --lua "$h" --out "$HERE/.build/fuzz-corohost"
}

BASE=${FUZZ_BASE:-$((RANDOM * 32768 + RANDOM + 100000))}
[ $FULL = 0 ] || export FUZZ_NOTEMPS=1
from() { echo "$BASE..$((BASE + $1 - 1))"; }  # N: that many seeds, --full

export -f corohost rpalloc asynchook dump1 dumpcheck fuzz nodebug force runjobs
export SRC HERE REL STOCK CPUS NCPU

# the builds; if one fails, the gate step reports it
CFG=release,check; [ $LIGHT = 1 ] || CFG=$CFG,ltests; [ $FULL = 1 ] && CFG=$CFG,asan,hardstack,mutate
timeout -k 5 300 "$HERE/gate.sh" --config $CFG --build > "$LOG/build.log" 2>&1
mkfifo "$LOG/pool"; exec {POOLFD}<>"$LOG/pool"; export POOLFD
printf "%${NCPU}s" >&"$POOLFD"

trap 'for p in $(jobs -p); do pkill -P "$p"; done; exit 130' INT TERM
if [ $FULL = 1 ]; then step gate "$HERE/gate.sh" --full
elif [ $LIGHT = 0 ]; then step gate "$HERE/gate.sh"; fi
if [ ! -x "$REL/lua" ]; then
  echo "check: no release build, remaining steps skipped"; echo "FAIL build" >> "$LOG/steps"
else
  [ -x "$STOCK" ] || { echo "check: building the stock binary (bench/build-engines.sh)";
                       timeout 300 "$SRC/bench/build-engines.sh" > "$LOG/stock-build.log" 2>&1; }
  if [ $LIGHT = 1 ]; then
    step dumpcheck dumpcheck
    step suite "$HERE/run.sh" --stock "$STOCK" --mode thr0 "$HERE/suite"
    step cases "$HERE/run.sh" --stock "$STOCK" --mode dflt,thr0 --out "$HERE/.build/cases" "$HERE/cases"
    step decide pooljob "$HERE/decide.sh" --lua "$REL/lua"
    for g in general t2 reg items ipairs; do step "fuzz-$g" fuzz "$g" 1..100 thr0,r1; done
  else
  step rpalloc rpalloc plain "1 2" -O2
  step asynchook pooljob asynchook
  step dumpcheck dumpcheck
  step suite "$HERE/run.sh" --stock "$STOCK" --mode "$([ $FULL = 1 ] && echo off,dflt,def,tier1,thr0,exit || echo off,dflt,tier1,thr0)" "$HERE/suite"
  step cases "$HERE/run.sh" --stock "$STOCK" --mode off,dflt,def,tier1,thr0,exit --out "$HERE/.build/cases" "$HERE/cases"
  # what the region compiler believes, against memory (without two that print the stack's size)
  step vcheck "$HERE/run.sh" --stock "$STOCK" --mode thr0 --lua "$HERE/.build/check/lua" --out "$HERE/.build/vcheck" \
    $(ls "$HERE"/cases/*.lua | grep -vE '/(call_tailn|tr_inl_ci)\.lua$')
  [ -x "$HERE/.build/ltests/lua" ] &&   # lua_assert on; T (external strings, ...)
    step run-ltests "$HERE/run.sh" --self --mode def,thr0,exit --lua "$HERE/.build/ltests/lua" --out "$HERE/.build/run-ltests"
  step decide pooljob "$HERE/decide.sh" --lua "$REL/lua"
  step recover pooljob "$HERE/recover.sh" --lua "$REL/lua"
  [ -z "${NOFUZZ:-}" ] || step fuzzall "$HERE/fuzzall.sh" --stock "$STOCK" --mode thr0,def,r1
  fi
  if [ $FULL = 1 ]; then
    ASAN_OPTIONS=detect_leaks=0 step rpalloc-san rpalloc san 3 -O1 \
      -fno-omit-frame-pointer -fsanitize=address,undefined -fno-sanitize-recover=undefined
    [ -x "$HERE/.build/asan/lua" ] &&
      DIFF_TIMEOUT=60 \
      step run-asan "$HERE/run.sh" --self --mode def,thr0,exit --lua "$HERE/.build/asan/lua" --out "$HERE/.build/run-asan"
    step fuzz-general fuzz general $(from 1000)
    step fuzz-t2 fuzz t2 $(from 1700) off,def,thr0,exit,t1,t7,r0,r1,r2
    step fuzz-reg fuzz reg $(from 1000) def,thr0,exit,r0,r1,r2,r3
    step fuzz-slot fuzz slot $(from 1000) def,thr0,exit,r0,r1,r2,r3
    step fuzz-call fuzz call $(from 1000)
    step fuzz-table fuzz table $(from 1000)
    step fuzz-items fuzz items $(from 1000) def,thr0,exit,r1
    step fuzz-arr fuzz arr $(from 1000) def,thr0,exit,r1,r3
    step fuzz-alias fuzz alias $(from 1000) def,thr0,exit,r1
    step fuzz-str fuzz str $(from 700)
    step fuzz-spec fuzz spec $(from 1000) off,def,thr0,exit
    step fuzz-gc fuzz gc $(from 1000)
    step fuzz-coro fuzz coro $(from 350)
    step fuzz-hook fuzz hook $(from 1000)
    step corohost corohost $(from 350)
    step fuzz-mm fuzz mm $(from 1000) def,thr0,exit,r0,r1
    step fuzz-obj fuzz obj $(from 1700) def,thr0,exit,t7,r0,r1
    step fuzz-chain fuzz chain $(from 1700) def,thr0,exit,t7,r0,r1
    step fuzz-meta fuzz meta $(from 1700) def,thr0,exit,r1
    step fuzz-fact fuzz fact $(from 1700) def,thr0,exit,t7,r0,r1
    step fuzz-mix fuzz mix $(from 1000)
    step fuzz-glob fuzz glob $(from 1000)
    step fuzz-lib fuzz lib $(from 500) def,thr0,exit,r1
    step fuzz-given fuzz given $(from 500) thr0,force
    step fuzz-fixed fuzz fixed $(from 500) thr0,force
    step fuzz-store fuzz store $(from 500) thr0,r0,r1
    step fuzz-stpress fuzz stpress $(from 500) thr0,r1,r2,r3
    step fuzz-parents fuzz parents $(from 500) thr0,r1
    step fuzz-long fuzz long $(from 500) thr0,r1
    step fuzz-concat fuzz concat $(from 500) thr0,r1
    step fuzz-pair fuzz pair $(from 1000) def,thr0,exit,r1
    step fuzz-ipairs fuzz ipairs $(from 1000) def,thr0,exit,r1
    step fuzz-hof fuzz hof $(from 1000) def,thr0,exit,r1
    step fuzz-iter fuzz iter $(from 1000) def,thr0,exit,r1
    step fuzz-all fuzz all $(from 1000) def,thr0,t7,exit
    step fuzz-zero fuzz zero $(from 1000) def,thr0,exit,r1
    step fuzz-carry fuzz carry $(from 1000) def,thr0,exit,r1
    step fuzz-sum fuzz sum $(from 1000) def,thr0,exit,r1
    step fuzz-keep fuzz keep $(from 1000) def,thr0,exit,r1
    step fuzz-val fuzz val $(from 1000) thr0,exit,r1
    step fuzz-fill fuzz fill $(from 1000) thr0,exit,r1
    step fuzz-opt fuzz opt $(from 1000) thr0,exit,r1
    step fuzz-ways fuzz ways $(from 1000) thr0,exit,r1
    step fuzz-live fuzz live $(from 1000) def,thr0,exit,r1
    step fuzz-open fuzz open $(from 1000)
    step fuzz-dead fuzz dead $(from 1000)
    step fuzz-temps fuzz temps $(from 1000) def,thr0,exit,r0,r1
    step strip nodebug $(from 1000) thr0,exit,r1 t2 temps reg slot live open mix
    step force "$HERE/run.sh" --stock "$STOCK" --mode force,force --lua "$HERE/.build/check/lua" --out "$HERE/.build/force"
    for g in ltests asan; do
      [ -x "$HERE/.build/$g/lua" ] && step "force-$g" "$HERE/run.sh" --self --mode force --lua "$HERE/.build/$g/lua" --out "$HERE/.build/force-$g" "$HERE/cases"
    done
    step fuzz-force force fuzz-force $(from 150) force,force
    step strip-force force strip-force $(from 50) force --strip
    step mutate "$HERE/mutate.sh"
  elif [ $LIGHT = 0 ]; then
    for g in general t2 call table items arr alias gc hook open; do step "fuzz-$g" fuzz "$g" 1..500; done
    step fuzz-reg fuzz reg 1..300 def,thr0,exit,r1,r3
    step fuzz-slot fuzz slot 1..500 def,thr0,exit,r1,r3
    step fuzz-str fuzz str 1..200
    step fuzz-coro fuzz coro 1..100
    step corohost corohost 1..100
    step fuzz-spec fuzz spec 1..500 off,def,thr0,exit
    step fuzz-mm fuzz mm 1..500 def,thr0,exit,r1
    step fuzz-obj fuzz obj 1..500 def,thr0,exit,r1
    step fuzz-chain fuzz chain 1..500 def,thr0,exit,r1
    step fuzz-meta fuzz meta 1..500 def,thr0,exit
    step fuzz-fact fuzz fact 1..500 def,thr0,exit,r1
    step fuzz-mix fuzz mix 1..300
    step fuzz-glob fuzz glob 1..500
    step fuzz-lib fuzz lib 1..150
    step fuzz-given fuzz given 1..200
    step fuzz-fixed fuzz fixed 1..200
    step fuzz-store fuzz store 1..300 thr0,r0,r1
    step fuzz-stpress fuzz stpress 1..200 thr0,r1,r2,r3
    step fuzz-parents fuzz parents 1..200 thr0,r1
    step fuzz-long fuzz long 1..200 thr0,r1
    step fuzz-concat fuzz concat 1..200 thr0,r1
    step fuzz-pair fuzz pair 1..300
    step fuzz-ipairs fuzz ipairs 1..400
    step fuzz-hof fuzz hof 1..400
    step fuzz-iter fuzz iter 1..400
    step fuzz-all fuzz all 1..200 thr0,def
    step fuzz-zero fuzz zero 1..400
    step fuzz-carry fuzz carry 1..400
    step fuzz-sum fuzz sum 1..400
    step fuzz-keep fuzz keep 1..400
    step fuzz-val fuzz val 1..400
    step fuzz-fill fuzz fill 1..400
    step fuzz-opt fuzz opt 1..400
    step fuzz-ways fuzz ways 1..400
    step fuzz-live fuzz live 1..300
    step fuzz-dead fuzz dead 1..200
    step fuzz-temps fuzz temps 1..500 def,thr0,exit,r0,r1
    step strip nodebug 1..150 thr0,r1 t2 temps reg slot live open mix
    step strip-cases "$HERE/run.sh" --strip --stock "$STOCK" --mode thr0 --lua "$HERE/.build/check/lua" --out "$HERE/.build/strip-cases" "$HERE/cases"
    step force "$HERE/run.sh" --stock "$STOCK" --mode force --lua "$HERE/.build/check/lua" --out "$HERE/.build/force" \
      $(ls "$HERE"/cases/[!_]*.lua | grep -vE '_audit_|/(call_tailn|t2_rec|tr_inl_c[a-z]*|tr_collect_slots)\.lua$')  # (_audit_: they compile a lot: --full; the others: sizes of memory, objects collected earlier)
    step fuzz-force force fuzz-force $(from 10) force
  fi
fi
wait
FAILS=$(grep -vc '^PASS' "$LOG/steps")
# a step that ended without a result is a failure too
[ "$(wc -l < "$LOG/steps")" -ge $N ] || FAILS=$((FAILS + 1))
printf 'check%s: %s (%d steps, %.1fs)\n' "$([ $FULL = 1 ] && echo ' --full'; [ $LIGHT = 1 ] && echo ' --light')" \
  "$([ $FAILS = 0 ] && echo "ALL PASS" || echo "$FAILS FAILED")" "$N" \
  "$(( ($(date +%s%N) - T0) / 1000000 ))e-3"
[ $FULL = 0 ] || echo "check --full: fuzz seeds from FUZZ_BASE=$BASE"
[ $FAILS = 0 ]
