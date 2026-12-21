#!/bin/sh
# Loop and function census over the studied suites (core + ext; never
# validation).  Builds an instrumented copy of the interpreter in a scratch
# directory (bench/census/pcc.patch + pcc.h: per-pc execution counts, call
# sites, argument/result/field types; JIT=0), runs every program once with it
# and once with the JIT under LUA_JIT_LOOPS=<file> (tier-2 status of every
# candidate loop, tier-1 per-pc counts), and joins the two in
# bench/census/census.lua.  Usage:
#   bench/census.sh [outdir]          (default /tmp/qlua-census)
#   -> <outdir>/census.md, <outdir>/abandon.md (bench/census/abandon.lua:
#      what tier 2 abandons, weighted by how often), <prog>.pcc / .jl raw files
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${1:-/tmp/qlua-census}
B="$OUT/build"
mkdir -p "$OUT" "$B"
# instrumented interpreter (scratch copy of the tree, never the tree itself)
cp "$ROOT"/*.c "$ROOT"/*.h "$ROOT"/makefile "$ROOT"/ljitgen.lua "$B"/
cp -r "$ROOT"/rpmalloc "$B"/
cp "$ROOT"/bench/census/pcc.h "$B"/
(cd "$B" && rm -f ./*.o ./*.d && patch -p1 -s < "$ROOT"/bench/census/pcc.patch &&
 taskset -c 16-31 make -s -j16 JIT=0 RPMALLOC=0 >/dev/null)
[ -x "$ROOT/lua" ] || { echo "build $ROOT/lua first"; exit 1; }
PROGS=""
for f in "$ROOT"/bench/*.lua "$ROOT"/bench/held/*.lua; do
  b=$(basename "$f" .lua)
  d=$(dirname "$f")
  ( cd "$d" &&
    PCC_OUT="$OUT/$b.pcc" timeout 60 "$B/lua" "$b.lua" >/dev/null 2>&1 ||
      echo "census: $b failed under the instrumented interpreter" >&2
    LUA_JIT_LOOPS="$OUT/$b.jl" timeout 20 "$ROOT/lua" "$b.lua" >/dev/null 2>"$OUT/$b.stats" ||
      echo "census: $b failed under the JIT" >&2 )
  PROGS="$PROGS $b"
done
timeout 120 "$ROOT/lua" "$ROOT/bench/census/census.lua" "$OUT" $PROGS > "$OUT/census.md"
timeout 120 "$ROOT/lua" "$ROOT/bench/census/abandon.lua" "$OUT" $PROGS > "$OUT/abandon.md"
echo "census: $OUT/census.md $OUT/abandon.md"
