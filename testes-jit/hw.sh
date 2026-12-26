#!/usr/bin/env bash
# testes-jit/hw.sh -- the first run on a real arm64 or riscv64 machine
#   hw.sh pack ARCH  after 'port.sh ARCH': its static binaries, the cases and
#                    this script, in .build/hw-ARCH.tar.gz
#   ./hw.sh run      there, in the unpacked directory (needs only bash and coreutils)
set -u
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 2
if [ "${1:-}" = pack ]; then
  P=.build/port-$2; D=.build/hw-$2
  rm -rf "$D"; mkdir -p "$D/jit" "$D/stock" &&
  cp "$P"/jit/{lua,icache,icstress} "$D/jit/" && cp "$P/stock/lua" "$D/stock/" && cp -r cases suite hw.sh "$D/" &&
  tar -C .build -czf "$D.tar.gz" "hw-$2" && echo "$PWD/$D.tar.gz"
  exit
fi
[ "${1:-}" = run ] || { sed -n 2,6p "$0"; exit 2; }
ulimit -c 0; HERE=$PWD; FAILS=0; mkdir -p out
report() { [ "$1" = 0 ] && echo "PASS $2" || { echo "FAIL $2"; FAILS=$((FAILS + 1)); }; }
echo "$(uname -srm), pages of $(getconf PAGESIZE) bytes, $(nproc) CPUs:"
grep -E '^(CPU (part|variant|revision)|uarch|isa|m(vendor|arch|imp)id)' /proc/cpuinfo | sort | uniq -c
for b in jit stock; do [ "$($b/lua -e "print(1)")" = 1 ] || { echo "hw: $b/lua does not run"; exit 2; }; done
export LUA_JIT_THRESHOLD=0
r=$(timeout 120 jit/icstress 30 2>&1); report $? "$r"
r=$(cd cases && timeout 120 ../jit/icache mem_code_full.lua t2_items.lua mem_code_reuse.lua 2>&1 > /dev/null); report $? "$r"
run() {        # jit|stock FILE ENV...
  (cd "$(dirname "$2")" && ulimit -S -s 1100 && env -i PATH="$HERE/$1:$PATH" LC_ALL=C "${@:3}" \
     timeout 60 lua "$(basename "$2")" < /dev/null 2>&1; echo "exit=$?") > "out/$c.$1"
}
bad=; n=0
for f in cases/[!_]*.lua suite/[!_]*/[!_]*.lua; do
  c=${f%.lua}; c=${c#cases/}; c=${c//\//.}
  [[ $c = nan_sign || $c = t2_val_edges ]] && continue  # (see port.sh)
  n=$((n + 1)); run stock "$f"
  for e in LUA_JIT_THRESHOLD=0 LUA_JIT_THRESHOLD=64; do
    run jit "$f" $e; cmp -s "out/$c.stock" "out/$c.jit" || { bad+=" $c($e)"; cp "out/$c.jit" "out/$c.$e"; }
  done
done
[ -z "$bad" ] && [ $n -gt 0 ]; report $? "$n cases against stock:${bad:- all equal} (outputs: out/)"
unset LUA_JIT_THRESHOLD; TIMEFORMAT=%R
for p in 'local s = 0 for i = 1, 2e8 do s = s + i * 0.5 end' \
         'local function f(n) if n < 2 then return n end return f(n-1) + f(n-2) end f(35)' \
         'local t = {} for r = 1, 100 do for i = 1, 2e5 do t[i] = (t[i] or 0) + r end end' \
         'local t = {} for i = 1, 5e6 do t[i % 64] = tostring(i % 100) .. "x" end'; do
  echo "stock $({ time stock/lua -e "$p"; } 2>&1) s, jit $({ time jit/lua -e "$p"; } 2>&1) s: $p"
done
[ $FAILS = 0 ] && echo "ALL PASS" || { echo "$FAILS FAILED"; exit 1; }
