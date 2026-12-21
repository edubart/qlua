#!/usr/bin/env bash
# bench/quick.sh -- compare two lua binaries over core + ext in ~15 s.
#   bench/quick.sh A B [run.sh options, e.g. --runs 9, or benchmark names]
# A, B: lua executables, e.g. of two worktrees or two builds; A A shows the
# noise.  Runs bench/run.sh (its checks, P-core pinning and cycle counters;
# each round runs A then B) on them with 5 rounds and prints, per program,
# the change from A to B in user-mode instructions and cycles.  'layout?': the
# cycles moved but the instructions did not, probably code placement
# (alignment, branch predictor) rather than the change itself.
set -euo pipefail
[[ $# -ge 2 ]] || { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
BENCH="$(cd "$(dirname "$0")" && pwd)"
a="$(realpath "$1")" b="$(realpath "$2")"; shift 2
for x in "$a" "$b"; do [[ -x "$x" && -f "$x" ]] || { echo "quick.sh: no binary $x" >&2; exit 2; }; done
for x in "$@"; do  # never the held-out suite
  case "$x" in
    --suite|--dir|*validation*) echo "quick.sh: core and ext only" >&2; exit 2 ;;
    -*|[0-9]*) ;;
    *) n="${x##*/}"; n="${n%%:*}"; n="${n%.lua}"
       [[ -f "$BENCH/$n.lua" || -f "$BENCH/held/$n.lua" ]] || { echo "quick.sh: no program '$x' in core or ext" >&2; exit 2; } ;;
  esac
done
mkdir -p "$BENCH/.build"
d="$(mktemp -d "$BENCH/.build/quick.XXXXXX")"; trap 'rm -rf "$d"' EXIT
mkdir "$d/A" "$d/B"; ln -s "$a" "$d/A/lua"; ln -s "$b" "$d/B/lua"   # paths of equal length
printf 'A=%s\nB=%s\n' "$d/A/lua" "$d/B/lua" >"$d/conf"
for v in ${!LUA_JIT*}; do unset "$v"; done
BENCH_CONF="$d/conf" BENCH_RESULTS="$d" "$BENCH/run.sh" --suite core,ext --metric cycles \
  --runs 5 --label quick "$@" >/dev/null 2>"$d/log" || { cat "$d/log" >&2; exit 1; }
echo "A = $a"; echo "B = $b"
"$BENCH/.build/lua-stock" "$BENCH/lib/report.lua" quick "$d/quick.tsv" A B
tail -n 1 "$d/log"
