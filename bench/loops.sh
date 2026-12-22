#!/usr/bin/env bash
# bench/loops.sh A B [run.sh options, e.g. --runs 9] -- compare two lua
# binaries on the small loops of bench/lib/loops.lua (as quick.sh does on
# core + ext): change from A to B in instructions and cycles, per loop.
set -euo pipefail
[[ $# -ge 2 ]] || { sed -n '2,4p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
BENCH="$(cd "$(dirname "$0")" && pwd)"
a="$(realpath "$1")" b="$(realpath "$2")"; shift 2
mkdir -p "$BENCH/.build"
d="$(mktemp -d "$BENCH/.build/loops.XXXXXX")"; trap 'rm -rf "$d"' EXIT
mkdir "$d/A" "$d/B" "$d/loops"; ln -s "$a" "$d/A/lua"; ln -s "$b" "$d/B/lua"
awk -v d="$d/loops" '/^--@ /{f = d "/" $2 ".lua"; next} f{print > f}' "$BENCH/lib/loops.lua"
printf 'A=%s\nB=%s\n' "$d/A/lua" "$d/B/lua" >"$d/conf"
for v in ${!LUA_JIT*}; do unset "$v"; done
BENCH_CONF="$d/conf" BENCH_RESULTS="$d" "$BENCH/run.sh" --dir "$d/loops" --metric cycles \
  --runs 5 --label loops "$@" >/dev/null 2>"$d/log" || { cat "$d/log" >&2; exit 1; }
"$BENCH/.build/lua-stock" "$BENCH/lib/report.lua" quick "$d/loops.tsv" A B
