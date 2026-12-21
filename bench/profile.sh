#!/usr/bin/env bash
# Cross-suite profiler for qlua-jit. See bench/README.md.
#
#   bench/profile.sh [--suite S]... [--ref LABEL] [--jobs N] [--cpus LIST]
#                    [--label L] [--lua BIN] [--repeat N] [bench ...]
#
# For every benchmark (default suites core + ext, also fresh; 'validation' and
# 'sealed' are refused: never profiled or tuned against), with the JIT on:
#  1. perf record -e cycles:u (cpu_core PMU) with LUA_JIT_DUMP, then every
#     sample is attributed to a category (bench/lib/profile.lua): the
#     interpreter, tier-1 code by opcode family, tier-2 regions, JIT
#     helpers, the compiler, and runtime subsystems (GC, alloc,
#     tables, strings, string library, C calls, other libraries, libc, rest);
#  2. a LUA_JIT_STATS=1 run: top 5 opcodes by tier-1 executions, tier-2
#     candidates/compiled/rejected with the reasons.
# --ref LABEL (default: the newest bench/results/*.tsv with qlua-jit and
# luajit): how far each benchmark is behind LuaJIT, for the opportunity
# ranking. --jobs N (default 6) benchmarks at a time on --cpus (default
# 2,4,6,12,14,0: one logical CPU per physical P-core). --lua BIN: binary to
# profile (default ./lua). --repeat N (default 5): perf runs per benchmark
# (the kernel caps sampling at perf_event_max_sample_rate, 7000/s here, so
# one 0.1 s run gives only ~700 samples). Output:
# bench/.build/profile/L.{tsv,md} (L defaults
# to 'latest'), the markdown also on stdout.
set -euo pipefail

T0=${EPOCHREALTIME/[.,]/}
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BENCH="$ROOT/bench"
LUA="$BENCH/.build/lua-stock"
PROF="$BENCH/lib/profile.lua"
REPORT="$BENCH/lib/report.lua"
OUTDIR="$BENCH/.build/profile"

die() { echo "profile.sh: ERROR: $*" >&2; exit 1; }
warn() { echo "profile.sh: warning: $*" >&2; }

suites=() specs=() ref="" repeat=5 jobs=6 cpus="2,4,6,12,14,0" label=latest bin="$ROOT/lua"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --suite) IFS=',' read -ra ss <<<"${2:?--suite needs a value}"; suites+=("${ss[@]}"); shift 2 ;;
    --ref) ref="${2:?--ref needs a value}"; shift 2 ;;
    --jobs|-j) jobs="${2:?--jobs needs a value}"; shift 2 ;;
    --cpus) cpus="${2:?--cpus needs a value}"; shift 2 ;;
    --label) label="${2:?--label needs a value}"; shift 2 ;;
    --lua) bin="${2:?--lua needs a value}"; shift 2 ;;
    --repeat) repeat="${2:?--repeat needs a value}"; shift 2 ;;
    -h|--help) sed -n '2,24p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --*) die "unknown option '$1' (see --help)" ;;
    *) specs+=("$1"); shift ;;
  esac
done
[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || die "--jobs must be a positive integer"
[[ "$repeat" =~ ^[1-9][0-9]*$ ]] || die "--repeat must be a positive integer"
[[ "$label" =~ ^[A-Za-z0-9._-]+$ ]] || die "label must match [A-Za-z0-9._-]+"
IFS=',' read -ra cpulist <<<"$cpus"
[[ $jobs -le ${#cpulist[@]} ]] || jobs=${#cpulist[@]}
[[ -x "$bin" ]] || die "no lua binary '$bin' (build it with make)"
bin="$(cd "$(dirname "$bin")" && pwd)/$(basename "$bin")"
command -v perf >/dev/null || die "perf not found in PATH"
[[ -x "$LUA" ]] || "$BENCH/build-engines.sh" >/dev/null || die "could not build bench/.build/lua-stock"
. "$BENCH/lib/cpulock.sh"; cpulock bench
EVENT="cycles:u"
# the highest sampling rate the kernel allows (it throttles above it)
FREQ=$(cat /proc/sys/kernel/perf_event_max_sample_rate 2>/dev/null || echo 4000)
[[ "$FREQ" =~ ^[0-9]+$ && $FREQ -ge 100 ]] || FREQ=4000
[[ -d /sys/bus/event_source/devices/cpu_core ]] && EVENT="cpu_core/cycles/u"
perf record -q -e "$EVENT" -o /dev/null true 2>/dev/null ||
  die "perf record -e $EVENT does not work here (perf_event_paranoid" \
      "$(cat /proc/sys/kernel/perf_event_paranoid 2>/dev/null) must be <= 2)"

# ---- benchmarks ------------------------------------------------------------
declare -A sdir=([core]="$BENCH" [ext]="$BENCH/held" [validation]="$BENCH/validation"
                [fresh]="$BENCH/fresh" [sealed]="$BENCH/sealed")
[[ ${#suites[@]} -gt 0 ]] || suites=(core ext)
for s in "${suites[@]}"; do
  [[ "$s" == validation || "$s" == sealed || "$s" == all ]] &&
    die "the validation and sealed suites are never profiled (only run at milestones)"
  [[ -n "${sdir[$s]:-}" ]] || die "unknown suite '$s' (core, ext, fresh)"
done
if [[ ${#specs[@]} -eq 0 ]]; then
  shopt -s nullglob
  for s in "${suites[@]}"; do
    for f in "${sdir[$s]}"/*.lua; do b="${f##*/}"; specs+=("$s/${b%.lua}"); done
  done
  shopt -u nullglob
fi
names=() files=()
for sp in "${specs[@]}"; do
  if [[ "$sp" == */* ]]; then s="${sp%%/*}" n="${sp#*/}"
  else
    s=""; n="$sp"
    for x in "${suites[@]}"; do [[ -f "${sdir[$x]}/$n.lua" ]] && { s="$x"; break; }; done
  fi
  [[ "$s" != validation && "$s" != sealed ]] || die "the $s suite is never profiled"
  [[ -n "$s" && -f "${sdir[$s]:-/nonexistent}/$n.lua" ]] || die "benchmark '$sp' not found"
  names+=("$s/$n"); files+=("${sdir[$s]}/$n.lua")
done
[[ ${#names[@]} -gt 0 ]] || die "no benchmarks"

# ---- reference results (how far behind LuaJIT) -------------------------------
if [[ -z "$ref" ]]; then
  for f in $(ls -t "$BENCH"/results/*.tsv 2>/dev/null); do
    if grep -q $'\tqlua-jit\t' "$f" && grep -q $'\tluajit\t' "$f"; then ref="$f"; break; fi
  done
fi
reftsv=-
if [[ -n "$ref" ]]; then
  if [[ -f "$ref" ]]; then reftsv="$ref"
  elif [[ -f "$BENCH/results/$ref.tsv" ]]; then reftsv="$BENCH/results/$ref.tsv"
  else die "no results for '$ref'"
  fi
fi

tmp="$(mktemp -d)"
pids=()
cleanup() {
  local p
  for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; done
  rm -rf "$tmp"
}
trap cleanup EXIT
refvals="$tmp/ref.tsv"
if [[ "$reftsv" != - ]]; then
  "$LUA" "$REPORT" value "$reftsv" >"$refvals" || die "could not read $reftsv"
else
  refvals=-
fi

echo "== profiling ${#names[@]} benchmarks with $bin ($jobs jobs on cpus ${cpulist[*]:0:$jobs};" \
     "ref ${reftsv##*/})" >&2

# profile1 J: benchmark J in $tmp/w$J (pinned by the caller); --repeat
# perf runs (each with its own JIT dump), attributions summed
profile1() {
  local j=$1 W="$tmp/w$1" f="${files[$1]}" r R
  mkdir -p "$W"; echo "${names[$j]}" >"$W/name"
  cd "$(dirname "$f")"
  for ((r = 1; r <= repeat; r++)); do
    R="$W/r$r"
    mkdir -p "$R/dump"
    echo "$bin" >"$R/bin"
    if ! env -u LUA_JIT -u LUA_JIT_THRESHOLD -u LUA_JIT_STRESS -u LUA_JIT_STATS \
        LUA_JIT_DUMP="$R/dump" timeout 60 perf record -q -e "$EVENT" -F "$FREQ" -m 16 \
        -o "$R/perf.data" "$bin" "$f" >"$R/out" 2>"$R/err"; then
      echo "FAIL: ${names[$j]}: perf run failed: $(head -c 300 "$R/err")" >&2; return 1
    fi
    perf script -i "$R/perf.data" --show-mmap-events -F ip,sym,dso >"$R/script.txt" 2>/dev/null ||
      { echo "FAIL: ${names[$j]}: perf script failed" >&2; return 1; }
    "$LUA" "$PROF" attr "$ROOT" "$R" || return 1
    rm -f "$R/perf.data" "$R/script.txt"
  done
  if ! env -u LUA_JIT -u LUA_JIT_THRESHOLD -u LUA_JIT_STRESS LUA_JIT_STATS=1 \
      timeout 60 "$bin" "$f" >"$W/out2" 2>"$W/stats.txt"; then
    echo "FAIL: ${names[$j]}: LUA_JIT_STATS run failed" >&2; return 1
  fi
  cmp -s "$W/r1/out" "$W/out2" || { echo "FAIL: ${names[$j]}: output differs between the runs" >&2; return 1; }
  awk -F'\t' '{ n[$1] += $2; if (!($1 in o)) { o[$1] = ++k; key[k] = $1 } }
    END { for (i = 1; i <= k; i++) print key[i] "\t" n[key[i]] }' "$W"/r*/attr.tsv >"$W/attr.tsv"
}

fail=0
declare -A slot_of=()
free=()
for ((k = 0; k < jobs; k++)); do free+=("$k"); done
reap() {
  local pid st=0 x np=()
  wait -n -p pid "${pids[@]}" && st=0 || st=$?
  free+=("${slot_of[$pid]}"); unset "slot_of[$pid]"
  for x in "${pids[@]}"; do [[ $x -ne $pid ]] && np+=("$x"); done
  pids=("${np[@]}")
  [[ $st -eq 0 ]] || fail=1
}
for j in "${!names[@]}"; do
  while [[ ${#free[@]} -eq 0 ]]; do reap; done
  sl="${free[0]}"; free=("${free[@]:1}")
  ( taskset -pc "${cpulist[$sl]}" $BASHPID >/dev/null && profile1 "$j" ) &
  pids+=("$!"); slot_of[$!]="$sl"
done
while [[ ${#pids[@]} -gt 0 ]]; do reap; done
[[ $fail -eq 0 ]] || die "profiling failed"

mkdir -p "$OUTDIR"
works=()
for j in "${!names[@]}"; do works+=("$tmp/w$j"); done
"$LUA" "$PROF" report "$OUTDIR/$label.tsv" "$OUTDIR/$label.md" "$refvals" "${works[@]}" ||
  die "report failed"
cat "$OUTDIR/$label.md"
echo >&2
echo "results: $OUTDIR/$label.tsv" >&2
echo "         $OUTDIR/$label.md" >&2
printf 'total wall time: %d.%03d s\n' $(( (${EPOCHREALTIME/[.,]/} - T0) / 1000000 )) \
  $(( (${EPOCHREALTIME/[.,]/} - T0) / 1000 % 1000 )) >&2
