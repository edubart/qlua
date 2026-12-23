#!/usr/bin/env bash
# bench/quick.sh A B [run.sh options or programs] -- compare two lua binaries, e.g.
# of two worktrees: instructions and cycles per program, change from A to B.
# A A shows the noise.  'layout?': cycles moved but instructions did not, probably
# where the code lies in memory rather than the change itself.
set -euo pipefail
[[ $# -ge 2 ]] || { sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
BENCH="$(cd "$(dirname "$0")" && pwd)"
a="$(realpath "$1")" b="$(realpath "$2")"; shift 2
[[ -x "$BENCH/.build/lua-stock" ]] || "$BENCH/build-engines.sh" >/dev/null
d="$(mktemp -d "$BENCH/.build/quick.XXXXXX")"; trap 'rm -rf "$d"' EXIT
mkdir "$d/A" "$d/B"; ln -s "$a" "$d/A/lua"; ln -s "$b" "$d/B/lua"   # paths of equal length
BENCH_ENGINES="A=$d/A/lua"$'\n'"B=$d/B/lua" BENCH_RESULTS="$d" BENCH_REPORT=quick \
  "$BENCH/run.sh" --runs 5 --jobs 4 "$@" 2>"$d/log" || { cat "$d/log" >&2; exit 1; }
