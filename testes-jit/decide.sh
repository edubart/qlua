#!/usr/bin/env bash
# testes-jit/decide.sh -- JIT decisions pinned by cases (README.md).
#   decide.sh [--lua BIN] [CASE ...]
# A case may pin what the JIT decides on it (not visible in its output,
# which must equal stock Lua's): each line '-- decide: TEXT' of the case
# must be a substring of the tier-2 statistics line ('[jit] tier2: ...')
# printed under LUA_JIT_THRESHOLD=0 LUA_JIT_STATS=1.  The environment
# passes through (mutate.sh sets LUA_JIT_MUTATE).  Exit status 1 when a
# decision differs.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LUA=$HERE/.build/release/lua
[ "${1:-}" = --lua ] && { LUA=$(cd "$(dirname "$2")" && pwd)/$(basename "$2"); shift 2; }
CASES=("$@")
[ ${#CASES[@]} -eq 0 ] && CASES=($(grep -l '^-- decide: ' "$HERE"/cases/[!_]*.lua))
rc=0; n=0
for c in "${CASES[@]}"; do
  c=$HERE/cases/$(basename "$c" .lua).lua
  grep -q '^-- decide: ' "$c" || continue
  n=$((n + 1))
  st=$(cd "$HERE/cases" && : | LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_STATS=1 \
       timeout -k 2 20 "$LUA" "$(basename "$c")" 2>&1 >/dev/null | grep '^\[jit\] tier2: candidates')
  while IFS= read -r want; do
    want=${want#-- decide: }
    if ! printf '%s' "$st" | grep -qF -- "$want"; then
      echo "FAIL decide $(basename "$c" .lua): wants '$want' in: ${st:-(no tier2 line)}"
      rc=1
    fi
  done < <(grep '^-- decide: ' "$c")
done
[ $n -gt 0 ] || { echo "decide: FAILED, no cases"; rc=1; }
[ $rc = 0 ] && echo "decide: $n cases, every decision as pinned"
exit $rc
