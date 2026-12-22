#!/usr/bin/env bash
# testes-jit/hw-arm64.sh -- first run on a real arm64 machine: what qemu cannot show
#   hw-arm64.sh build   cross-build (static) into .build/hw-arm64.tar.gz
#   ./hw-arm64.sh run   there, in the unpacked directory: 3 minutes, no tools needed
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if [ "${1:-}" = build ]; then
  SRC=$(cd "$HERE/.." && pwd); D=$HERE/.build/hw-arm64; X=aarch64-linux-gnu-
  rm -rf "$D" "$D-src"; mkdir -p "$D" "$D-src/"{jit,stock}
  cp -p "$SRC"/*.c "$SRC"/*.h "$SRC"/*.lua "$SRC/makefile" "$D-src/jit/"; cp -rp "$SRC/rpmalloc" "$D-src/jit/"
  git -C "$SRC" archive "$(sed -n 's/^STOCK_COMMIT=//p' "$SRC/bench/build-engines.sh")" | tar -x -C "$D-src/stock"
  for d in jit stock; do
    timeout 600 make -C "$D-src/$d" -j 4 CC=${X}gcc HOSTCC=gcc "AR=${X}gcc-ar rc" RANLIB=${X}gcc-ranlib \
      MYLDFLAGS=-static lua liblua.a > "$D-src/$d.log" 2>&1 || { echo "build failed: $D-src/$d.log"; exit 1; }
    cp "$D-src/$d/lua" "$D/lua-$d"
  done
  cc() { timeout 100 ${X}gcc -O2 -I"$D-src/jit" "$@" -static -lm -ldl -lpthread 2>> "$D-src/cc.log" || exit 1; }
  cc "$HERE/icstress.c" "$D-src/jit/liblua.a" -o "$D/icstress"
  cc "$HERE/icache.c" "$D-src/jit/liblua.a" -Wl,--wrap=mmap64,--wrap=mprotect,--wrap=__clear_cache -o "$D/icache"
  cc -fno-builtin "$HERE/patch_arm64.c" -o "$D/patch"
  cp -r "$HERE/cases" "$HERE/icache_fill.lua" "$HERE/a53scan.lua" "$0" "$D/"
  tar -C "$HERE/.build" -czf "$D.tar.gz" hw-arm64 && echo "$D.tar.gz"
  exit
fi
[ "${1:-}" = run ] || { sed -n 2,5p "$0"; exit 2; }
cd "$HERE"; ulimit -c 0; FAILS=0
ok() { local rc=$1; shift; [ "$rc" = 0 ] && echo "PASS $*" || { echo "FAIL $*"; FAILS=$((FAILS + 1)); }; }
echo "$(uname -srm), pages of $(getconf PAGESIZE), $(nproc) CPUs"
grep -E 'CPU (part|variant|revision)' /proc/cpuinfo | sort | uniq -c
grep -m1 Features /proc/cpuinfo
./patch; ok $? "patches, veneer"
LUA_JIT_THRESHOLD=0 timeout 120 ./icstress 30; ok $? "new code at old addresses, two CPUs"
for s in 0 4096; do  # (an arena that is no multiple of 64 KB: 4 KB pages only)
  [ $s = 0 ] || [ "$(getconf PAGESIZE)" = 4096 ] || continue
  SHIFT=$s LUA_JIT_THRESHOLD=0 timeout 120 ./icache icache_fill.lua 5 > /dev/null 2> icache.$s; ok $? "arena full, shift $s: $(tail -n 1 icache.$s)"
done
mkdir -p out/jit out/stock dump; ln -sf "$HERE/lua-jit" out/jit/lua; ln -sf "$HERE/lua-stock" out/stock/lua
bad=
one() { (cd cases && ulimit -S -s 1100 && : | env -i PATH="$HERE/out/$1:$PATH" LC_ALL=C "${@:3}" timeout 60 lua "$2.lua" 2>&1; echo "exit=$?"); }
for c in $(cd cases && ls | grep -v '^_' | sed 's/\.lua$//' | grep -v nan_sign); do
  one stock "$c" A=1 > out/ref
  for m in LUA_JIT_THRESHOLD=0 LUA_JIT_THRESHOLD=64; do one jit "$c" $m > out/got; cmp -s out/ref out/got || { bad="$bad $c[$m]"; cp out/got "out/$c.$m"; }; done
done
[ -z "$bad" ]; ok $? "cases against stock$bad"
(cd cases && for c in t2_items t2_audit_tables table_append; do LUA_JIT_THRESHOLD=0 LUA_JIT_DUMP=$HERE/dump timeout 60 ../lua-jit $c.lua; done) > /dev/null 2>&1
./lua-stock a53scan.lua dump | tail -n 1
grep -q '0xd03' /proc/cpuinfo && echo "Cortex-A53: revisions up to r0p4 have erratum 843419, places above are at risk"
for e in "lua-stock" "lua-jit"; do for p in \
  'local s = 0 for i = 1, 1e8 do s = s + i * 0.5 end' \
  'local function f(n) if n < 2 then return n end return f(n-1) + f(n-2) end f(35)' \
  'local t = {} for r = 1, 50 do for i = 1, 2e5 do t[i] = (t[i] or 0) + r end end' \
  'local n = 0 for i = 1, 5e6 do n = n + #tostring(i % 100) end'; do
  s=$(date +%s%N); "./$e" -e "$p"; echo "  $(( ($(date +%s%N) - s) / 1000000 )) ms  $e  ${p:0:50}"; done; done
[ $FAILS = 0 ] && echo "ALL PASS" || { echo "$FAILS FAILED"; exit 1; }
