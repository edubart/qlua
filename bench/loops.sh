#!/usr/bin/env bash
# bench/loops.sh A B [run.sh options, e.g. --runs 9] -- quick.sh on the small loops
# of bench/lib/loops.lua.
set -euo pipefail
BENCH="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$BENCH/.build"
d="$(mktemp -d "$BENCH/.build/loops.XXXXXX")"; trap 'rm -rf "$d"' EXIT
awk -v d="$d" '/^--@ /{f = d "/" $2 ".lua"; print "--@ loop small=0" > f; next} f{print > f}' \
  "$BENCH/lib/loops.lua"
BENCH_DIR="$d" "$BENCH/quick.sh" "$@"
