#!/usr/bin/env bash
# testes-jit/port.sh [--quick] ARCH -- tests of a port, cross-compiled and run under
# qemu-user (or on such a machine): 5 minutes on 8 CPUs, not part of
# check.sh.  Logs and outputs are in .build/port-ARCH/.
# --quick: under a minute, between two full runs: the build, the stencils, a
# quarter of the cases (another one each time), some fuzz seeds.
#   build   the JIT and stock Lua for ARCH (arm64, riscv64)
#   lua-tests  the programs of suite/, both tiers at once
#   cases   cases/*.lua with everything compiled, a sample with an exit after
#           every instruction too; those of tier 2 also with the self-check of
#           regions, one register per class; the pinned decisions; two guards
#           removed that amd64 cannot test
#   asserts a third of the cases with lua_assert on (another one each time)
#   suite   the upstream testes files, one by one, portable mode
#   hooks   asynchronous hooks, many states
#   winhost errors, yields, threads and many states in winhost.c (windows only)
#   icache  a model of the instruction cache, with the whole arena in use; icstress
#           (two threads, code at the address of old code) proves something only
#           on hardware (hw.sh)
#   fuzz    100 seeds of most generators (coro: 30 in corohost.c), with the
#           self-check of regions
# CC=clang in the environment: with clang (arm64 only); its logs are in
# .build/port-ARCH-clang/.
# ARCH may also be 'windows': 64-bit Windows, built by MinGW GCC, run by wine
# (each binary in its own prefix in .build/, as L:\\lua.exe).  Then the
# reference is stock Lua for Windows, and left out are: 'hooks' and
# 'icstress' (POSIX signals and threads), 'icache' (wraps mmap), 'guards'
# (needs sections of ELF; the code is amd64's), and what stock fails there.
# The reference is stock Lua of this machine; what differs from it is
# compared with stock Lua of ARCH, because a platform may print something
# else (0/0 is a positive NaN on both).
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SRC=$(cd "$HERE/.." && pwd)
QUICK=0; [ "${1:-}" = --quick ] && { QUICK=1; shift; }
ARCH=${1:-}
# decisions not looked at: too slow; over 1 MB of code; counts by the size of the code
NOPIN="mem_code_reuse|t2_many_loops|t2_ver_cap"
case "$ARCH" in
  arm64) CPU=aarch64 ;;
  windows) CPU=x86_64 ;;
  riscv64) CPU=riscv64 ;;
  *) sed -n 2,30p "$0"; exit 2 ;;
esac
. "$HERE/pool.sh"
OUT=$HERE/.build/port-$ARCH${CC:+-$CC}; mkdir -p "$OUT/bin" "$OUT/stock-bin"
STOCK=$SRC/bench/.build/lua-stock
[ -x "$STOCK" ] || { echo "port: building the stock binary (bench/build-engines.sh)"
  timeout 300 "$SRC/bench/build-engines.sh" > "$OUT/stock-build.log" 2>&1
  [ -x "$STOCK" ] || { echo "port: no stock binary $STOCK (see $OUT/stock-build.log)"; exit 2; }; }
STOCK_COMMIT=$(sed -n 's/^STOCK_COMMIT=//p' "$SRC/bench/build-engines.sh")

# too slow under emulation (over 20 s)
SKIPCASES="mem_code_reuse t2_audit_bits t2_audit_cmp t2_audit_ops"
# half a minute to two each; by hand: DIFF_TIMEOUT=400 run.sh --lua .build/port-ARCH/bin/lua
# --stock .build/port-ARCH/stock-bin/lua suite/lang/late-*.lua suite/lib/late.lua
SKIPSUITE="late.*"
# with the default threshold only (it compiles thousands of functions: a
# minute, in the emulated 'memchr' of 'heapalloc')
DEFFILES="constructs.lua"
# the order of the operands of '+' and '*' decides which of two NaNs comes
# out; stock leaves it to GCC, which swaps them on arm64 (ljit_numop.h does
# not): the reference is our interpreter
SELFCASES="nan_sign t2_val_edges"
# not with one register per class: they print how much memory the stack got, and
# values in slots make frames larger (the same on amd64)
R1SKIP="t2_inl_stack|tr_inl_(checks|ci)"

X=$CPU-linux-gnu-; RUN="qemu-$CPU -0 lua"
T=lua; SKIPFILES=; STOCKARGS=(); HOSTLIBS="-DLUA_USE_LINUX -ldl -lpthread"
if [ $ARCH = windows ]; then
  X=x86_64-w64-mingw32-; T=lua.exe; SKIPFILES="files.lua"; HOSTLIBS=; SKIPSUITE=none
  STOCKARGS=(MYLIBS= MYCFLAGS=-std=gnu99)
  SELFCASES="$SELFCASES mm_unwind"  # (stock takes a minute, with wine's malloc)
  # (the servers would go on, and hold the lock of cpulock.sh)
  trap 'for p in "$OUT"/wine-*; do WINEPREFIX=$p wineserver -k; done' EXIT
  # (the value of a boolean as a float: whatever was in the slot before)
  SKIPCASES="$SKIPCASES debug_setlocal_loops"
elif [ "$(uname -m)" = $CPU ]; then X=; RUN="-a lua"; fi
CC=${CC:+$CC -target $CPU-linux-gnu${X:+ --sysroot=/usr/$CPU-linux-gnu}}; CC=${CC:-${X}gcc}
ulimit -c 0
FAILS=0
t0=$SECONDS
report() {     # NAME STATUS TEXT
  [ "$2" = 0 ] && set -- "$1" PASS "$3" || { FAILS=$((FAILS + 1)); set -- "$1" FAIL "$3"; }
  printf '%-5s %-12s %4ds  %s\n' "$2" "$1" $((SECONDS - t0)) "$3"; t0=$SECONDS
}

# ---------------------------------------------------------------- build
build() {      # DIR MAKEARGS...: (the sources are in DIR)
  local d=$1; shift
  taskset -c "$CPUS" timeout 300 make -C "$d" -j "$NCPU" CC="$CC" HOSTCC=gcc \
    "AR=${X}gcc-ar rc" RANLIB=${X}gcc-ranlib MYLDFLAGS=-static "$@" > "$d/make.log" 2>&1 ||
    { echo "port: BUILD FAILED (see $d/make.log)"; exit 1; }
}
wrapper() {    # DIR BIN [NAME]: DIR/lua (or NAME) runs BIN, whose argv[0] is 'lua'
  local w="exec $RUN \"$2\""
  if [ $ARCH = windows ]; then  # (the program of drive L:)
    local p; p=$OUT/wine-$(basename "$1")-${3:-lua}; export WINEDEBUG=-all
    [ -d "$p/dosdevices" ] || WINEPREFIX=$p timeout 100 wineboot -i > /dev/null 2>&1
    mkdir -p "$p/l"; cp "${2%.exe}.exe" "$p/l/lua.exe"; ln -sfn ../l "$p/dosdevices/l:"
    WINEPREFIX=$p wineserver -p  # (and its services, which keep their output open)
    WINEPREFIX=$p timeout 30 wine cmd /c exit > /dev/null 2>&1 < /dev/null
    w="WINEPREFIX=\"$p\" WINEDEBUG=-all HOME=\"$p\" exec wine 'L:\\\\lua.exe'"
  fi
  printf '#!/bin/bash\n%b "$@"\n' "$w" > "$1/${3:-lua}"; chmod +x "$1/${3:-lua}"
}
if [ ! -x "$OUT/stock/$T" ]; then
  mkdir -p "$OUT/stock"; git -C "$SRC" archive "$STOCK_COMMIT" | tar -x -C "$OUT/stock"
  build "$OUT/stock" ${STOCKARGS[@]+"${STOCKARGS[@]}"} lua
fi
for d in jit check mutate ltests; do  # (make rebuilds what changed)
  mkdir -p "$OUT/$d/testes"
  cp -pu "$SRC"/*.c "$SRC"/*.h "$SRC"/*.lua "$SRC/makefile" "$OUT/$d/"
  cp -pu "$SRC"/testes/*.lua "$OUT/$d/testes/"
done
build "$OUT/jit" $T; build "$OUT/check" TESTS=-DLUAJ_T2CHECK $T
[ $ARCH = windows ] || [ $QUICK = 1 ] || build "$OUT/mutate" TESTS=-DLUAJ_MUTATE $T
wrapper "$OUT/bin" "$OUT/jit/lua"; wrapper "$OUT/stock-bin" "$OUT/stock/lua"
wrapper "$OUT/bin" "$OUT/check/lua" check
[ $ARCH = windows ] || [ $QUICK = 1 ] || wrapper "$OUT/bin" "$OUT/mutate/lua" mutate
LUA=$OUT/bin/lua; ASTOCK=$OUT/stock-bin/lua
# does it compile anything at all?
mkdir -p "$OUT/dump"; find "$OUT/dump" -type f -delete
r=$(LUA_JIT_THRESHOLD=0 LUA_JIT_DUMP=$OUT/dump timeout 10 "$LUA" -e \
    'local s = 0; for i = 1, 10 do s = s + i * 0.5 end; print(s)' 2>&1)
[ "${r%$'\r'}" = 27.5 ] && [ -n "$(ls "$OUT/dump")" ]; report build $? "$r, $(ls "$OUT/dump" | grep -c bin) functions compiled"

# the generated stencils are the programs GCC made
(cd "$OUT/jit" && timeout 60 "$STOCK" "$HERE/stencilcheck.lua" ljit_stencils.h ljit_s_*.o) \
   > "$OUT/stencilcheck.log" 2>&1
report stencilcheck $? "$(tail -n 1 "$OUT/stencilcheck.log")"
# (clang has the scratch register as an argument; ljitgen looks on x86-64)
case $ARCH-$CC in *clang*|windows*) ;; *)
  "$STOCK" "$HERE/scratchcheck.lua" "$ARCH" "${X}objdump" "$OUT"/jit/ljit_s_t[2m].o > "$OUT/scratchcheck.log"
  report scratchcheck $? "$(tail -n 1 "$OUT/scratchcheck.log")" ;;
esac
if [ -f "$HERE/patch_$ARCH.c" ]; then  # relocations at their borders
  timeout 60 $CC -O1 -w -fno-builtin -I"$SRC" "$HERE/patch_$ARCH.c" -static -o "$OUT/jit/patch" 2> "$OUT/patch.log" &&
    wrapper "$OUT/bin" "$OUT/jit/patch" patch && timeout 60 "$OUT/bin/patch" >> "$OUT/patch.log"
  report patch $? "$(tail -n 1 "$OUT/patch.log")"
fi

# ---------------------------------------------------------------- cases
cases() {      # NAME BIN MODE CASE...: against stock here, the rest against stock there
  local n=$1 b=$OUT/bin/$2 m=$3 l=$OUT/$1.log bad rc=0; shift 3
  [ $# -gt 0 ] || { report "$n" 1 "no cases"; return; }
  if [ $ARCH = windows ]; then bad=$*  # (lines end differently)
  else DIFF_TIMEOUT=30 "$HERE/run.sh" --lua "$b" --stock "$STOCK" --mode "$m" \
    --out "$OUT/$n" "$@" > "$l" 2>&1; rc=$?
  bad=$(sed -nE "s|^(DIFF\|TIMEOUT\|CRASH): (\S+).*|$HERE/\2|p" "$l" | sort -u)
  # (it fails without naming a test: an error of its own)
  [ $rc = 0 ] || [ -n "$bad" ] || { report "$n" 1 "$(tail -n 1 "$l")"; return; }; fi
  [ -z "$bad" ] || DIFF_TIMEOUT=60 "$HERE/run.sh" --lua "$b" --stock "$ASTOCK" --mode "$m" \
    --out "$OUT/$n-2" $bad > "$l.2" 2>&1
  report "$n" $? "$# cases, $(wc -w <<< "$bad") of them judged by stock of $ARCH"
  [ -z "$bad" ] || grep -A9 -E '^(DIFF|TIMEOUT|CRASH)' "$l.2" | cut -c1-150
}
ALL=$(ls "$HERE"/cases/*.lua | sed 's/.*\///; s/\.lua$//' | grep -v '^_' |
      grep -vxF "$(tr ' ' '\n' <<< "$SKIPCASES $SELFCASES")")
if [ $QUICK = 1 ]; then
  Q=$((RANDOM % 4)); ALL=$(awk "NR % 4 == $Q" <<< "$ALL")
  cases cases lua thr0 $(grep -vE '^(t2|tr)_' <<< "$ALL")
  cases cases-t2 check thr0,r1 $(grep -E '^(t2|tr)_' <<< "$ALL" | grep -vxE "$R1SKIP")
else
cases cases lua thr0 $ALL
cases lua-tests lua thr0 $(alltests | grep /testes-jit/suite/ | grep -vE "/($SKIPSUITE)[.]lua")
cases cases-t2 check r1,exit $(grep -E '^(t2|tr)_' <<< "$ALL" | grep -vxE "$R1SKIP")
cases cases-exit lua exit $(grep -vE '^(t2|tr)_' <<< "$ALL" | awk 'NR % 4 == 1')
fi
if [ $ARCH != windows ] && [ $QUICK = 0 ]; then  # lua_assert on: a third, another one each time
  build "$OUT/ltests" TESTS="-DLUA_USER_H='\"ltests.h\"' -Og -g" $T
  wrapper "$OUT/bin" "$OUT/ltests/lua" ltests
  Q=$((RANDOM % 3))
  DIFF_TIMEOUT=60 "$HERE/run.sh" --self --lua "$OUT/bin/ltests" --mode thr0 --out "$OUT/run-ltests" \
    $(awk "NR % 3 == $Q" <<< "$ALL" | grep -v late) > "$OUT/run-ltests.log" 2>&1
  report asserts $? "$(tail -n 1 "$OUT/run-ltests.log")"
fi
"$HERE/run.sh" --self --lua "$LUA" --mode thr0,exit --out "$OUT/self" $SELFCASES > "$OUT/self.log" 2>&1
report cases-self $? "$(tail -n 1 "$OUT/self.log")"
"$HERE/decide.sh" --lua "$LUA" $(grep -l '^-- decide: ' "$HERE"/cases/*.lua | grep -vE "$NOPIN") > "$OUT/decide.log" 2>&1
report decide $? "$(tail -n 1 "$OUT/decide.log")"
find "$OUT/dump" -type f -delete
for c in t2_items t2_audit_tables table_append; do  # the code of many functions
  (cd "$HERE/cases" && LUA_JIT_THRESHOLD=0 LUA_JIT_DUMP=$OUT/dump timeout 30 "$LUA" $c.lua) > /dev/null 2>&1
done
"$STOCK" "$HERE/dumpcheck.lua" -$ARCH "$OUT/dump" > "$OUT/dumpcheck.log" 2>&1
report dumpcheck $? "$(tail -n 1 "$OUT/dumpcheck.log")"

if [ $ARCH != windows ] && [ $QUICK = 0 ]; then
# guards that amd64 does not need, or tests by a trap (mutate.sh): without them
# their case must fail here
r=
for g in t2.ftoi.range:tr_bit_float t2.idiv.zero:tr_div_zero; do
  for m in none "${g%:*}"; do
    (cd "$HERE/cases" && LUA_JIT_MUTATE=${m#none} LUA_JIT_THRESHOLD=0 timeout 60 "$OUT/bin/mutate" "${g#*:}.lua") > "$OUT/guard.$m" 2>&1
  done
  cmp -s "$OUT/guard.none" "$OUT/guard.${g%:*}" && r="$r ${g%:*} not caught"
done
[ -z "$r" ]; report guards $? "${r:-caught}"
fi

# ---------------------------------------------------------------- fuzz
fuzz() {       # GEN SEEDS MODES [ARGS]: the build that checks its regions against
               # stock Lua of ARCH (many programs print NaNs)
  local g=() n=fuzz-$1 a=$1 b=$2 m=$3; shift 3
  [ "$a" = general ] || g=(--gen "$a")
  [ $# -gt 0 ] || set -- --lua "$OUT/bin/check" --stock "$ASTOCK"
  FUZZ_RECHECK=300 "$HERE/fuzz.sh" "${g[@]}" --seeds "$b" --mode "$m" --out "$OUT/$n" "$@" > "$OUT/$n.log" 2>&1
  report "$n" $? "$(tail -n 1 "$OUT/$n.log" | cut -d' ' -f2-), $m"
  grep -A7 -E '^(DIFF|TIMEOUT|GENFAIL)' "$OUT/$n.log" | cut -c1-150
}
if [ $QUICK = 1 ]; then
  for g in t2 reg items; do fuzz $g 1..30 thr0,r1; done
  echo "port --quick $ARCH: $([ $FAILS = 0 ] && echo ALL PASS || echo "$FAILS FAILED"), ${SECONDS}s"
  exit $((FAILS > 0))
fi

# ---------------------------------------------------------------- icache
make -C "$OUT/jit" CC="$CC" HOSTCC=gcc "AR=${X}gcc-ar rc" RANLIB=${X}gcc-ranlib liblua.a >> "$OUT/jit/make.log" 2>&1
host() {       # NAME [LDFLAGS]: NAME.c, a host of the library
  timeout 60 $CC -O1 -std=gnu99 -I"$OUT/jit" "$HERE/$1.c" "$OUT/jit/liblua.a" \
    -lm $HOSTLIBS -static ${2:-} -o "$OUT/jit/$1" 2> "$OUT/$1.log" && wrapper "$OUT/bin" "$OUT/jit/$1" "$1"
}
if [ $ARCH = windows ]; then  # (threads end in any order)
  rm -f "$OUT"/winhost.LUA_JIT*
  host winhost && for m in LUA_JIT=0 LUA_JIT_THRESHOLD=0; do
    env $m timeout 100 "$OUT/bin/winhost" 160 2>&1 | sed '/^after/d; s/, virtual.*//' | sort > "$OUT/winhost.$m"
  done
  cmp "$OUT"/winhost.LUA_JIT* && [ "$(grep -c '^thread 0' "$OUT/winhost.LUA_JIT=0")" = 8 ]
  report winhost $? "$(grep states "$OUT/winhost.LUA_JIT_THRESHOLD=0")"
else
host icache -Wl,--wrap=mmap64,--wrap=mprotect,--wrap=__clear_cache,--wrap=__riscv_flush_icache && (cd "$HERE/cases" &&
  LUA_JIT_THRESHOLD=0 timeout 60 "$OUT/bin/icache" mem_code_full.lua t2_items.lua) > "$OUT/icache.out" 2>&1
report icache $? "$(tail -n 1 "$OUT/icache.out")"
host icstress && LUA_JIT_THRESHOLD=0 timeout 60 taskset -c "$CPUS" "$OUT/bin/icstress" 1 2 > "$OUT/icstress.out" 2>&1
report icstress $? "$(tail -n 1 "$OUT/icstress.out")"
fi

# ---------------------------------------------------------------- suite
suite1() {     # ENV FILE
  local rc
  (cd "$OUT/jit/testes" && ulimit -S -s 1100 && : | env -i PATH="$OUT/bin:$PATH" HOME="$HOME" "$1" \
     timeout -k 3 60 lua -e "_port=true" -W "$HERE/suite.lua" -port "$2") > "$OUT/suite/$2.log" 2>&1; rc=$?
  [ $rc = 0 ] && grep -q '^final OK' "$OUT/suite/$2.log" || { echo "FAILED $2 ($rc, see $OUT/suite/$2.log)"; return 1; }
}
export -f suite1; export OUT HERE
mkdir -p "$OUT/suite"
FILES=$(cd "$SRC/testes" && "$STOCK" "$HERE/suite.lua" | tr ' ' '\n' | grep -vxF "$SKIPFILES")
for f in $FILES; do
  e=LUA_JIT_THRESHOLD=0; [[ " $DEFFILES " = *" $f "* ]] && e=LUA_JIT_THRESHOLD=64
  echo "suite1 $e $f"
done | runjobs "port-$ARCH" > "$OUT/suite.log" 2>&1
rc=$?; [ -n "$FILES" ] || rc=1
report suite $rc "$(wc -w <<< "$FILES") files$(sed 's/^/; /' "$OUT/suite.log" | tr -d '\n')"

# ---------------------------------------------------------------- hooks
# asynchronous hooks and many states (asynchook.c), as in check.sh
if [ $ARCH != windows ]; then
hooks() {      # MODE SCRIPT ENV...
  local m=$1 s=$2; shift 2
  env -i "$@" taskset -c "$CPUS" timeout -k 2 200 "$OUT/bin/asynchook" "${SDIR:-$HERE}/$s.lua" > "$OUT/$s.$m" 2>/dev/null
}
host asynchook && {
  hooks off asynchook LUA_JIT=0 & hooks thr0 asynchook LUA_JIT_THRESHOLD=0 &
  hooks exit asynchook LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit &
  wait
  [ -s "$OUT/asynchook.off" ] && cmp "$OUT/asynchook.off" "$OUT/asynchook.thr0" &&
    cmp "$OUT/asynchook.off" "$OUT/asynchook.exit"
}
report asynchook $? "$(wc -l < "$OUT/asynchook.off") lines, off thr0 exit"
# (half a minute; signals 8 times slower: emulated, a hook can take longer than
# the time to the next signal, and the program gets nowhere, JIT or not)
sed 's/tick(us, ev, cnt)/tick(8 * us, ev, cnt)/' "$HERE/hookstate.lua" > "$OUT/hookstate.lua"
SDIR=$OUT hooks thr0 hookstate LUA_JIT_THRESHOLD=0 & HS=$!
fi

for g in general call table spec str; do fuzz $g 1..100 thr0,exit; done
for g in t2 reg items chain lib pair ipairs zero live; do fuzz $g 1..100 thr0,exit,r1; done
for g in gc hook; do fuzz $g 1..100 thr0,exit; done
if [ $ARCH = windows ]; then  # (not emulated: there is time for the others)
  for g in mm obj fact; do fuzz $g 1..100 thr0,exit,r1; done
  fuzz mix 1..100 thr0,exit
fi
host corohost || report corohost 1 "not built (see $OUT/corohost.log)"
[ ! -x "$OUT/bin/corohost" ] || fuzz coro 1..30 thr0,exit --lua "$OUT/bin/corohost"  # (the reference: LUA_JIT=0)
if [ $ARCH != windows ]; then
wait $HS; [ "$(cat "$OUT/hookstate.thr0")" = $'bad\t0\tnil\tnil' ]; report hookstate $? "thr0"
fi

echo "port $ARCH: $([ $FAILS = 0 ] && echo ALL PASS || echo "$FAILS FAILED"), ${SECONDS}s;" \
  "left out: cases $SKIPCASES $([ "$SKIPSUITE" = none ] || echo "late*"); default threshold: $DEFFILES${SKIPFILES:+; left out: files $SKIPFILES}"
[ $FAILS = 0 ]
