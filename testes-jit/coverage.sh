#!/usr/bin/env bash
# testes-jit/coverage.sh -- what Lua tests cover of stock Lua's C code (gcov, gcovr).
#   coverage.sh [--upstream] [FILE...]   default: cases/ and suite/; --upstream: testes/
# Prints lines and branches per C file; the lines never run are marked "#####"
# in .build/gcov/*.c.gcov.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); SRC=$(cd "$HERE/.." && pwd)
. "$HERE/pool.sh"
D=$HERE/.build/gcov
if [ ! -x "$D/lua" ]; then
  mkdir -p "$D"
  git -C "$SRC" archive "$(sed -n 's/^STOCK_COMMIT=//p' "$SRC/bench/build-engines.sh")" | tar -x -C "$D"
  (cd "$D" && rm -f onelua.c ltests.c && ls *.c | sed 's/\.c$//' | taskset -c "$CPUS" xargs -P "$NCPU" -I{} \
     gcc -std=gnu99 -O0 --coverage -DLUA_USE_LINUX -c {}.c &&
   gcc --coverage -Wl,-E -o lua *.o -lm -ldl) || exit 1
fi
find "$D" -maxdepth 1 \( -name '*.gcda' -o -name '*.gcov' \) -delete
one() {        # FILE
  cd "$(dirname "$1")" && ulimit -S -s 1100 && : |
    env -i PATH="$D:$PATH" LC_ALL=C timeout -k 2 60 lua "$(basename "$1")" > /dev/null 2>&1; true
}
up() { cd "$D/testes" && ulimit -S -s 1100 && : | timeout -k 2 60 ../lua -e "_port=true" -W "$HERE/suite.lua" -port "$1" > /dev/null 2>&1; true; }
export -f one up; export D HERE
if [ "${1:-}" = --upstream ]; then (cd "$D/testes" && ../lua "$HERE/suite.lua") | tr ' ' '\n' | sed 's/^/up /'
elif [ $# -gt 0 ]; then realpath "$@" | sed 's/^/one /'
else ls "$HERE"/cases/[!_]*.lua "$HERE"/suite/[!_]*/[!_]*.lua | sed 's/^/one /'; fi | runjobs
cd "$D" && gcov -b *.gcda > /dev/null &&
  gcovr --root . -j "$NCPU" --csv 2>/dev/null | awk -F, 'NR > 1 {
    printf "%-12s lines %5d/%-5d %5.1f%%   branches %5d/%-5d %5.1f%%\n", $1, $3, $2, 100 * $4, $6, $5, 100 * $7
    l += $3; L += $2; b += $6; B += $5 }
    END { printf "%-12s lines %5d/%-5d %5.1f%%   branches %5d/%-5d %5.1f%%\n", "all", l, L, 100 * l / L, b, B, 100 * b / B }'
