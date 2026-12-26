#!/usr/bin/env bash
# bench/run.sh [options] [program[:N] ...] -- time the programs of bench/programs,
# or of BENCH_DIR (bench/more, apps, judge, exam; all of them, or the named ones, N being the size) on all engines.
#   --small        a short run of each program: does compiling pay off so soon?
#   --runs N       rounds; a round runs every engine once (default 5; --small 11)
#   --engines a,b  of stock, luajit, interp, tier1, jit, cost (default all)
#   --jobs N       programs at a time, each on a P-core of its own (default 2)
#   --label L      name of the results, bench/results/L.{tsv,md} (default: last,
#                  or small)
# Builds what it runs.  Fails if a program fails or prints something else on one
# engine.  See README.md; quick.sh compares two binaries.
set -euo pipefail
BENCH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RESULTS="${BENCH_RESULTS:-$BENCH/results}"
DIR="${BENCH_DIR:-$BENCH/programs}"
CPUS=(2 4 6 12 14 0 8 10)   # one of each P-core, the two faster ones last
die() { echo "run.sh: $*" >&2; exit 1; }

runs= filter= jobs=2 label= SMALL=
while [[ "${1:-}" == --* ]]; do
  case "$1" in
    --small) SMALL=1; shift; continue ;;
    --runs) runs="$2" ;;
    --engines) filter=",$2," ;;
    --jobs) jobs="$2" ;;
    --label) label="$2" ;;
    *) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
  esac
  shift 2
done
runs="${runs:-$((${SMALL:-0} ? 11 : 5))}" label="${label:-${SMALL:+small}}" label="${label:-last}"
[[ "$runs$jobs" =~ ^[0-9]+$ && $jobs -le ${#CPUS[@]} ]] || die "bad number"

# ---- engines: 'name=[VAR=value ...] executable'; quick.sh gives its own
W="$BENCH/.build"; mkdir -p "$W" "$RESULTS"
if [[ -z "${BENCH_ENGINES:-}" ]]; then
  "$BENCH/build-engines.sh" >/dev/null 2>&1 || die "build-engines.sh failed"
  "$BENCH/../testes-jit/gate.sh" --build --config release || die "build failed"
  B="$(cd "$BENCH/../testes-jit/.build" && pwd)"
  BENCH_ENGINES="stock=$W/lua-stock
luajit=$(command -v luajit || true)
interp=LUA_JIT=0 $B/release/lua
tier1=LUA_JIT_TIER=1 $B/release/lua
jit=$B/release/lua
cost=$W/lua-stats"
fi
ENGINES=
while IFS= read -r e; do
  [[ -z "$filter" || "$filter" == *",${e%%=*},"* ]] || continue
  [[ -n "${e#*=}" ]] && ENGINES+="$e"$'\n' || echo "run.sh: no ${e%%=*} here" >&2
done <<<"$BENCH_ENGINES"
[[ -n "$ENGINES" ]] || die "no engines"
[[ "$W/runperf" -nt "$BENCH/lib/runperf.c" ]] || cc -O2 -o "$W/runperf" "$BENCH/lib/runperf.c"

# ---- one program on the CPU of its slot: a line per run in $TMP/NAME
one() {
  local file name=${1%%:*} n kind small out ref= us cyc ins rss cost r e cmd
  file=$DIR/$name.lua; [[ $name == empty ]] && file=$TMP/empty.lua
  taskset -pc "$(cut -d' ' -f$((SLOT + 1)) <<<"$CPULIST")" $BASHPID >/dev/null
  IFS=' =' read -r _ kind _ small <"$file"
  [[ -n "$SMALL" ]] && n=${small%% *} || n=
  [[ "$1" == *:* ]] && n=${1#*:}
  for ((r = 0; r < RUNS; r++)); do
    # (every other round in the opposite order)
    while IFS= read -r e; do
      [[ $e == luajit=* && $small == *lua5.5 ]] && continue   # (it has no such integers)
      read -ra cmd <<<"${e#*=}"
      timeout 60 "$W/runperf" "$TMP/$name.perf" "${cmd[@]}" "$file" $n \
          >"$TMP/$name.out" 2>"$TMP/$name.err" </dev/null ||
        { echo "FAIL: $name on ${e%%=*}: $(head -n 5 "$TMP/$name.err")" >&2; return 255; }
      out=$(<"$TMP/$name.out")
      [[ "$out" != *$'\n'* ]] || out="cksum $(cksum <"$TMP/$name.out")"   # (all but bench/programs)
      ref=${ref:-$out}
      [[ -n "$out" && "$out" == "$ref" ]] ||
        { printf 'FAIL: %s on %s printed\n%s\nand not\n%s\n' "$name" "${e%%=*}" "$out" "$ref" >&2; return 255; }
      read -r us cyc ins rss <"$TMP/$name.perf"
      cost=$(sed -n 's/^\[jit\] cost: //p' "$TMP/$name.err")
      printf '%s\t' "$kind" "$name" "${e%%=*}" "$us" "$cyc" "$ins" "$rss" "${cost:--}" >>"$TMP/$name.tsv"
      echo "$out" >>"$TMP/$name.tsv"
    done < <(((r % 2)) && tac <<<"${ENGINES%$'\n'}" || echo "${ENGINES%$'\n'}")
  done
  echo "  $name" >&2
}
export -f one

# ---- run
[[ $# -gt 0 ]] || set -- $(cd "$DIR" && ls -- *.lua | sed 's/\.lua$//')
for p; do [[ -f "$DIR/${p%%:*}.lua" ]] || die "no program '$p'"; done
. "$BENCH/lib/cpulock.sh"; cpulock bench
unset ${!LUA_JIT*}
TMP="$(mktemp -d "$W/run.XXXXXX")"; trap 'rm -rf "$TMP"' EXIT
printf -- '--@ empty small=0\nprint("empty")\n' >"$TMP/empty.lua"
export W TMP DIR SMALL ENGINES RUNS=$runs CPULIST="${CPUS[*]}"
echo "== $# programs, $(grep -c . <<<"$ENGINES") engines, $runs runs, $jobs jobs" >&2
printf '%s\n' empty "$@" | xargs -P "$jobs" -n 1 --process-slot-var=SLOT bash -c 'one "$1"' _ ||
  die "failed, no results"
{
  echo "# $(git -C "$BENCH" log -1 --format='commit %h')$(git -C "$BENCH" diff --quiet HEAD -- .. ':!results' || echo ' and changes')," \
    "$(sed -n 's/^model name[[:space:]]*: //p' /proc/cpuinfo | head -n 1)," \
    "$(luajit -v 2>/dev/null | cut -d' ' -f1-2), $runs runs, $jobs jobs${SMALL:+, short runs}, $(date +%F)"
  for p in empty "$@"; do cat "$TMP/${p%%:*}.tsv"; done
} >"$RESULTS/$label.tsv"
"$W/lua-stock" "$BENCH/lib/report.lua" "${BENCH_REPORT:-full}" "$RESULTS/$label.tsv" >"$RESULTS/$label.md"
cat "$RESULTS/$label.md"
echo "== $RESULTS/$label.md, ${SECONDS} s" >&2
