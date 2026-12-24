#!/usr/bin/env bash
# bench/profile.sh [--lua BIN] [--repeat N] [--label L] [program ...] -- where the
# cycles of the JIT go, for the programs of bench/programs (default all):
#  1. perf record with LUA_JIT_DUMP, --repeat times (default 5: the kernel
#     limits the sampling rate); each sample is put in a category
#     (bench/lib/profile.lua): interpreter, tier-1 code by kind of opcode, tier-2
#     regions, helpers, the compiler, garbage collector, tables, strings, ...
#  2. a LUA_JIT_STATS=1 run: which loops got no region, and why.
# BIN: default the release build of testes-jit/gate.sh.  Results:
# bench/.build/profile/L.{tsv,md} (default latest).  Needs perf.
set -euo pipefail
BENCH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$BENCH/.."
OUT="$BENCH/.build/profile"
CPUS=(2 4 6 12 14 0)
die() { echo "profile.sh: $*" >&2; exit 1; }

bin= REPEAT=5 label=latest
while [[ "${1:-}" == --* ]]; do
  case "$1" in
    --lua) bin="$(realpath "$2")" ;;
    --repeat) REPEAT="$2" ;;
    --label) label="$2" ;;
    *) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
  esac
  shift 2
done
"$BENCH/build-engines.sh" >/dev/null 2>&1 || die "build-engines.sh failed"
if [[ -z "$bin" ]]; then
  "$ROOT/testes-jit/gate.sh" --build --config release || die "build failed"
  bin="$(realpath "$ROOT/testes-jit/.build/release/lua")"
fi
EVENT=cycles:u
[[ -d /sys/bus/event_source/devices/cpu_core ]] && EVENT=cpu_core/cycles/u
perf record -q -e "$EVENT" -o /dev/null true 2>/dev/null ||
  die "perf record does not work here (perf_event_paranoid must be <= 2)"

profile1() {   # NAME: --repeat perf runs of a program, their samples added up
  local f="$BENCH/programs/$1.lua" D="$TMP/$1" r R
  taskset -pc "$(cut -d' ' -f$((SLOT + 1)) <<<"$CPULIST")" $BASHPID >/dev/null
  mkdir -p "$D"; echo "$1" >"$D/name"
  for ((r = 1; r <= REPEAT; r++)); do
    R="$D/r$r"; mkdir -p "$R/dump"; echo "$bin" >"$R/bin"
    LUA_JIT_DUMP="$R/dump" timeout 60 perf record -q -e "$EVENT" -F max -m 16 \
      -o "$R/perf.data" "$bin" "$f" >"$R/out" 2>"$R/err" &&
    perf script -i "$R/perf.data" --show-mmap-events -F ip,sym,dso >"$R/script.txt" 2>/dev/null &&
    "$BENCH/.build/lua-stock" "$BENCH/lib/profile.lua" attr "$ROOT" "$R" ||
      { echo "FAIL: $1: $(head -c 300 "$R/err")" >&2; return 255; }
    rm -f "$R/perf.data" "$R/script.txt"
  done
  LUA_JIT_STATS=1 timeout 60 "$bin" "$f" >"$D/out" 2>"$D/stats.txt" &&
    cmp "$D/r1/out" "$D/out" || return 255
  awk -F'\t' '{ n[$1] += $2; if (!($1 in o)) { o[$1] = ++k; key[k] = $1 } }
    END { for (i = 1; i <= k; i++) print key[i] "\t" n[key[i]] }' "$D"/r*/attr.tsv >"$D/attr.tsv"
}
export -f profile1

[[ $# -gt 0 ]] || set -- $(cd "$BENCH/programs" && ls -- *.lua | sed 's/\.lua$//')
. "$BENCH/lib/cpulock.sh"; cpulock bench
unset ${!LUA_JIT*}
mkdir -p "$OUT"
TMP="$(mktemp -d "$BENCH/.build/prof.XXXXXX")"; trap 'rm -rf "$TMP"' EXIT
export BENCH ROOT TMP EVENT REPEAT bin CPULIST="${CPUS[*]}"
printf '%s\n' "$@" | xargs -P ${#CPUS[@]} -n 1 --process-slot-var=SLOT bash -c 'profile1 "$1"' _ ||
  die "failed"
"$BENCH/.build/lua-stock" "$BENCH/lib/profile.lua" report "$OUT/$label.tsv" "$OUT/$label.md" "${@/#/$TMP/}"
cat "$OUT/$label.md"
