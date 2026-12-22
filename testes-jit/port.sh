#!/usr/bin/env bash
# testes-jit/port.sh ARCH -- tests of a port, cross-compiled and run under
# qemu-user (or on such a machine): 2 minutes on 8 CPUs, not part of
# check.sh.  Logs and outputs are in .build/port-ARCH/.
#   build   the JIT and stock Lua for ARCH (arm64)
#   cases   cases/*.lua with everything compiled, a sample with an exit after
#           every instruction too
#   suite   the upstream testes files, one by one, portable mode
#   hooks   asynchronous hooks, many states
#   fuzz    100 seeds of five generators, a sample with exits too
# The reference is stock Lua of this machine; what differs from it is
# compared with stock Lua of ARCH, because a platform may print something
# else (on arm64: 0/0 is a positive NaN).
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SRC=$(cd "$HERE/.." && pwd)
ARCH=${1:-}
case "$ARCH" in
  arm64) CPU=aarch64 ;;
  *) sed -n 2,16p "$0"; exit 2 ;;
esac
. "$HERE/pool.sh"
OUT=$HERE/.build/port-$ARCH; mkdir -p "$OUT/bin" "$OUT/stock-bin"
STOCK=$SRC/bench/.build/lua-stock
STOCK_COMMIT=$(sed -n 's/^STOCK_COMMIT=//p' "$SRC/bench/build-engines.sh")

# too slow under emulation (over 20 s)
SKIPCASES="mem_code_reuse t2_audit_bits t2_audit_cmp t2_audit_ops"
# with the default threshold only (it compiles thousands of functions: a
# minute, in the emulated 'memchr' of 'heapalloc')
DEFFILES="constructs.lua"
# the order of the operands of '+' and '*' decides which of two NaNs comes
# out; stock leaves it to GCC, which swaps them on arm64 (ljit_numop.h does
# not): the reference is our interpreter
SELFCASES="nan_sign"

X=$CPU-linux-gnu-; RUN="qemu-$CPU -0 lua"
[ "$(uname -m)" = $CPU ] && { X=; RUN="-a lua"; }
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
  taskset -c "$CPUS" timeout 300 make -C "$d" -j "$NCPU" CC=${X}gcc HOSTCC=gcc \
    "AR=${X}gcc-ar rc" RANLIB=${X}gcc-ranlib MYLDFLAGS=-static "$@" lua > "$d/make.log" 2>&1 ||
    { echo "port: BUILD FAILED (see $d/make.log)"; exit 1; }
}
wrapper() {    # DIR BIN [NAME]: DIR/lua (or NAME) runs BIN, whose argv[0] is 'lua'
  printf '#!/bin/bash\nexec %s "%s" "$@"\n' "$RUN" "$2" > "$1/${3:-lua}"; chmod +x "$1/${3:-lua}"
}
if [ ! -x "$OUT/stock/lua" ]; then
  mkdir -p "$OUT/stock"; git -C "$SRC" archive "$STOCK_COMMIT" | tar -x -C "$OUT/stock"
  build "$OUT/stock"
fi
mkdir -p "$OUT/jit/testes" "$OUT/jit/rpmalloc"   # (make rebuilds what changed)
cp -pu "$SRC"/*.c "$SRC"/*.h "$SRC"/*.lua "$SRC/makefile" "$OUT/jit/"
cp -pu "$SRC"/testes/*.lua "$OUT/jit/testes/"; cp -pu "$SRC"/rpmalloc/* "$OUT/jit/rpmalloc/"
build "$OUT/jit"
wrapper "$OUT/bin" "$OUT/jit/lua"; wrapper "$OUT/stock-bin" "$OUT/stock/lua"
LUA=$OUT/bin/lua; ASTOCK=$OUT/stock-bin/lua
# does it compile anything at all?
mkdir -p "$OUT/dump"; find "$OUT/dump" -type f -delete
r=$(LUA_JIT_THRESHOLD=0 LUA_JIT_DUMP=$OUT/dump timeout 10 "$LUA" -e \
    'local s = 0; for i = 1, 10 do s = s + i * 0.5 end; print(s)' 2>&1)
[ "$r" = 27.5 ] && [ -n "$(ls "$OUT/dump")" ]; report build $? "$r, $(ls "$OUT/dump" | grep -c bin) functions compiled"

# the generated stencils are the programs GCC made
(cd "$OUT/jit" && timeout 60 "$STOCK" "$HERE/stencilcheck.lua" ljit_stencils.h ljit_s_*.o) \
   > "$OUT/stencilcheck.log" 2>&1
report stencilcheck $? "$(tail -n 1 "$OUT/stencilcheck.log")"

# ---------------------------------------------------------------- cases
cases() {      # NAME MODE CASE...: against stock here, the rest against stock there
  local n=$1 m=$2 l=$OUT/$1.log bad; shift 2
  DIFF_TIMEOUT=30 "$HERE/stockdiff.sh" --lua "$LUA" --stock "$STOCK" --mode "$m" \
    --out "$OUT/$n" "$@" > "$l" 2>&1
  bad=$(sed -nE 's/^(DIFF|TIMEOUT|TIMEOUT\(ref\)): (\S+).*/\2/p' "$l" | sort -u)
  [ -z "$bad" ] || DIFF_TIMEOUT=60 "$HERE/stockdiff.sh" --lua "$LUA" --stock "$ASTOCK" --mode "$m" \
    --out "$OUT/$n-2" $bad > "$l.2" 2>&1
  report "$n" $? "$# cases, $(wc -w <<< "$bad") of them judged by stock of $ARCH"
  [ -z "$bad" ] || grep -A9 -E '^(DIFF|TIMEOUT)' "$l.2" | cut -c1-150
}
ALL=$(ls "$HERE"/cases/*.lua | sed 's/.*\///; s/\.lua$//' | grep -v '^_' |
      grep -vxF "$(tr ' ' '\n' <<< "$SKIPCASES $SELFCASES")")
cases cases thr0 $ALL
cases cases-exit exit $(awk 'NR % 4 == 1' <<< "$ALL")
"$HERE/diff.sh" --lua "$LUA" --mode thr0,exit --out "$OUT/self" $SELFCASES > "$OUT/self.log" 2>&1
report cases-self $? "$(tail -n 1 "$OUT/self.log")"

# ---------------------------------------------------------------- suite
suite1() {     # ENV FILE
  local rc
  (cd "$OUT/jit/testes" && ulimit -S -s 1100 && : | env -i PATH="$OUT/bin:$PATH" HOME="$HOME" "$1" \
     timeout -k 3 60 lua -e "_port=true" -W "$HERE/suite.lua" -port "$2") > "$OUT/suite/$2.log" 2>&1; rc=$?
  [ $rc = 0 ] && grep -q '^final OK' "$OUT/suite/$2.log" || { echo "FAILED $2 ($rc, see $OUT/suite/$2.log)"; return 1; }
}
export -f suite1; export OUT HERE
mkdir -p "$OUT/suite"
FILES=$(cd "$SRC/testes" && "$STOCK" "$HERE/suite.lua")
for f in $FILES; do
  e=LUA_JIT_THRESHOLD=0; [[ " $DEFFILES " = *" $f "* ]] && e=LUA_JIT=1
  echo "suite1 $e $f"
done | runjobs "port-$ARCH" > "$OUT/suite.log" 2>&1
report suite $? "$(wc -w <<< "$FILES") files$(sed 's/^/; /' "$OUT/suite.log" | tr -d '\n')"

# ---------------------------------------------------------------- hooks
# asynchronous hooks and many states (asynchook.c), as in check.sh
hooks() {      # MODE SCRIPT ENV...
  local m=$1 s=$2; shift 2
  env -i "$@" taskset -c "$CPUS" timeout -k 2 200 "$OUT/bin/asynchook" "$HERE/$s.lua" > "$OUT/$s.$m" 2>/dev/null
}
make -C "$OUT/jit" CC=${X}gcc HOSTCC=gcc "AR=${X}gcc-ar rc" RANLIB=${X}gcc-ranlib liblua.a >> "$OUT/jit/make.log" 2>&1 &&
timeout 60 ${X}gcc -O1 -std=gnu99 -DLUA_USE_LINUX -I"$OUT/jit" "$HERE/asynchook.c" "$OUT/jit/liblua.a" \
  -lm -ldl -static -o "$OUT/jit/asynchook" 2> "$OUT/asynchook.log" && {
  wrapper "$OUT/bin" "$OUT/jit/asynchook" asynchook
  hooks off asynchook LUA_JIT=0 & hooks thr0 asynchook LUA_JIT_THRESHOLD=0 &
  hooks exit asynchook LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit &
  hooks thr0 hookstate LUA_JIT_THRESHOLD=0 & wait
  [ -s "$OUT/asynchook.off" ] && cmp "$OUT/asynchook.off" "$OUT/asynchook.thr0" &&
    cmp "$OUT/asynchook.off" "$OUT/asynchook.exit" && [ "$(cat "$OUT/hookstate.thr0")" = $'bad\t0\tnil\tnil' ]
}
report asynchook $? "$(wc -l < "$OUT/asynchook.off") lines, off thr0 exit; hookstate.lua thr0"

# ---------------------------------------------------------------- fuzz
fuzz() {       # GEN SEEDS MODE
  local g=() n=fuzz-$1 rc=0 s l
  [ "$3" = thr0 ] || n=$n-$3
  l=$OUT/$n.log; [ "$1" = general ] || g=(--gen "$1")
  FUZZ_REFRUNS=1 FUZZ_RECHECK=0 "$HERE/fuzz.sh" "${g[@]}" --seeds "$2" --lua "$LUA" \
    --stock "$STOCK" --mode "$3" --out "$OUT/$n" > "$l" 2>&1
  local bad=$(sed -nE 's/^(DIFF|TIMEOUT) seed ([0-9]+).*/\2/p' "$l")
  grep -q '^fuzz: seeds' "$l" && ! grep -q GENFAIL "$l" || rc=1
  for s in $bad; do
    FUZZ_RECHECK=300 "$HERE/fuzz.sh" "${g[@]}" --seeds "$s..$s" --lua "$LUA" --stock "$ASTOCK" \
      --mode "$3" --out "$OUT/$n-$s" > "$l.$s" 2>&1 || { rc=1; grep -A7 -E '^(DIFF|TIMEOUT)' "$l.$s"; }
  done
  report "$n" $rc "seeds $2, $(wc -w <<< "$bad") of them judged by stock of $ARCH"
}
for g in general call table spec str; do fuzz $g 1..100 thr0; done
for g in general call table spec str; do fuzz $g 101..125 exit; done

echo "port $ARCH: $([ $FAILS = 0 ] && echo ALL PASS || echo "$FAILS FAILED"), ${SECONDS}s;" \
  "left out: cases $SKIPCASES; default threshold: $DEFFILES"
[ $FAILS = 0 ]
