#!/usr/bin/env bash
# bench/causes.sh OUT [program.lua ...] -- where the cycles go, by place: for each
# program OUT/NAME.tsv (bench/lib/causes.lua tells the columns), how often each
# piece of region code ran (OUT/NAME.cnt), regions made and rejected and checks
# that failed (OUT/NAME.rej); prints the causes over all of them.  Builds the tree
# with -DLUAJ_PROF.  RUNS=5 runs of each; EVENT= and COUNT= another event and its
# period (EVENT=cpu_core/frontend_retired.l1i_miss/upp COUNT=1009).  Needs perf, and the call stack of Intel CPUs.
set -euo pipefail
B="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$(mkdir -p "$1" && cd "$1" && pwd)"; shift
bin="$B/.build/prof-src/lua"
if [[ -z "${NOBUILD:-}" ]]; then
  mkdir -p "$B/.build/prof-src"
  (cd "$ROOT" && cp -pr *.c *.h *.lua makefile rpmalloc "$B/.build/prof-src/")
  taskset -c 16-31 make -C "$B/.build/prof-src" -j16 CWARNS=-DLUAJ_PROF >"$OUT/build.log" 2>&1 ||
    { tail "$OUT/build.log" >&2; exit 1; }
fi
one() {
  local n; n="$(basename "$1" .lua)"; local W="$OUT/work/$n" r
  taskset -pc "$(cut -d' ' -f$((SLOT + 1)) <<<"2 4 6 12 14 0")" $BASHPID >/dev/null
  rm -rf "$W"; mkdir -p "$W"
  for ((r = 0; r < ${RUNS:-5}; r++)); do
    mkdir -p "$W/$r/dump"
    LUA_JIT_DUMP="$W/$r/dump" timeout 60 perf record -q --per-thread -m 128 -c "${COUNT:-50003}" -j stack,u -o "$W/p.data" \
      -e "${EVENT:-cpu_core/cycles/upp}" "$bin" "$1" >"$W/out" 2>"$W/err" || { echo "FAIL $n" >&2; return 255; }
    perf script -i "$W/p.data" --show-mmap-events -F ip,brstack 2>/dev/null |
      "$B/.build/lua-stock" "$B/lib/causes.lua" attr "$W/$r" "$bin" >"$W/$r.tsv"
  done
  mkdir -p "$W/c"
  LUA_JIT_DUMP="$W/c" LUA_JIT_COUNT=1 timeout 60 "$bin" "$1" >"$W/out2" 2>"$W/err" && cmp "$W/out" "$W/out2"
  awk -F'\t' '{ k = $0; sub(/^[^\t]*\t/, "", k); n[k] += $1 } END { for (k in n) print n[k] "\t" k }' \
    "$W"/[0-9].tsv | sort -rn >"$OUT/$n.tsv"
  grep '^[XRG]' "$W/c/items.txt" >"$OUT/$n.rej" || true
  "$B/.build/lua-stock" "$B/lib/causes.lua" count "$W/c" | sort -rn >"$OUT/$n.cnt"
  rm -rf "$W"
}
export -f one; export B OUT bin
. "$B/lib/cpulock.sh"; cpulock bench
unset ${!LUA_JIT*}
printf '%s\n' "$@" | xargs -P 6 -n 1 --process-slot-var=SLOT bash -c 'one "$1"' _
"$B/.build/lua-stock" "$B/lib/causes.lua" report $(printf '%s\n' "$@" | sed "s|.*/\(.*\)\.lua$|$OUT/\1.tsv|")
