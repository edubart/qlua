#!/usr/bin/env bash
# Benchmark runner. See bench/README.md.
#
#   bench/run.sh [--label L] [--runs N] [--engines a,b] [--reuse REF]
#                [--cpu C] [--dir DIR] [--check] [bench[:N] ...]
#   bench/run.sh --compare LABEL_A LABEL_B
#
# Each benchmark runs --runs rounds (default 3); a round runs every engine
# once. Every run is timed and verified: exit status 0 and one output line,
# identical across engines and runs, or the whole run aborts. Reports the MIN
# time per engine. --check: one untimed round, prints outputs and peak RSS.
# --reuse REF: engines not selected by --engines are not run; their numbers
# come from bench/results/REF.tsv (refused if a benchmark file changed since).
# Results: bench/results/L.tsv and bench/results/L.md. --compare: speedups.
set -euo pipefail

T0=${EPOCHREALTIME/[.,]/}
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BENCH="$ROOT/bench"
RESULTS="$BENCH/results"
CONF="$BENCH/engines.conf"
LUA="$BENCH/.build/lua-stock"
REPORT="$BENCH/lib/report.lua"

die() { echo "run.sh: ERROR: $*" >&2; exit 1; }
warn() { echo "run.sh: warning: $*" >&2; }
usage() { sed -n '2,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

ensure_stock() {
  if [[ ! -x "$LUA" ]]; then
    "$BENCH/build-engines.sh" >/dev/null || die "could not build bench/.build/lua-stock"
  fi
}

# LABEL or path -> results TSV path
resolve_tsv() {
  if [[ -f "$1" ]]; then echo "$1"
  elif [[ -f "$RESULTS/$1.tsv" ]]; then echo "$RESULTS/$1.tsv"
  else die "no results for '$1' (looked for '$1' and $RESULTS/$1.tsv)"
  fi
}

label="" runs=3 engines_filter="" cpu=2 dir="$BENCH" check=0 reuse=""
specs=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --label) label="${2:?--label needs a value}"; shift 2 ;;
    --runs) runs="${2:?--runs needs a value}"; shift 2 ;;
    --engines) engines_filter="${2:?--engines needs a value}"; shift 2 ;;
    --reuse) reuse="${2:?--reuse needs a value}"; shift 2 ;;
    --cpu) cpu="${2:?--cpu needs a value}"; shift 2 ;;
    --dir) dir="${2:?--dir needs a value}"; shift 2 ;;
    --compare)
      [[ $# -eq 3 ]] || die "usage: run.sh --compare LABEL_A LABEL_B"
      ensure_stock
      a="$(resolve_tsv "$2")"; b="$(resolve_tsv "$3")"
      exec "$LUA" "$REPORT" compare "$a" "$b" ;;
    --check) check=1; shift ;;
    -h|--help) usage; exit 0 ;;
    --*) die "unknown option '$1' (see --help)" ;;
    *) specs+=("$1"); shift ;;
  esac
done

[[ "$runs" =~ ^[1-9][0-9]*$ ]] || die "--runs must be a positive integer"
[[ "$cpu" =~ ^[0-9]+$ ]] || die "--cpu must be a single CPU number"
[[ -d "$dir" ]] || die "benchmark dir '$dir' does not exist"
dir="$(cd "$dir" && pwd)"
command -v taskset >/dev/null || die "taskset not found in PATH"
command -v sha256sum >/dev/null || die "sha256sum not found in PATH"
ensure_stock
cd "$ROOT"
reftsv=""
[[ -n "$reuse" ]] && reftsv="$(resolve_tsv "$reuse")"

dirty=no
git diff --quiet HEAD -- 2>/dev/null || dirty=yes
commit="$(git rev-parse --short HEAD)"
label="${label:-$commit}"
[[ "$label" =~ ^[A-Za-z0-9._-]+$ ]] || die "label must match [A-Za-z0-9._-]+"

# Pin this shell (and so every engine it starts) to one CPU.
taskset -pc "$cpu" $$ >/dev/null || die "could not pin to CPU $cpu"

# GNU time, if present, records peak RSS in --check mode (never when timing).
TIMEBIN=""
if [[ -x /usr/bin/time ]] && /usr/bin/time -f %M -o /dev/null true 2>/dev/null; then
  TIMEBIN=/usr/bin/time
fi

# ---- engines -----------------------------------------------------------------
declare -A want=()
if [[ -n "$engines_filter" ]]; then
  IFS=',' read -ra wl <<<"$engines_filter"
  for e in "${wl[@]}"; do want[$e]=1; done
fi
eng_names=() eng_cmds=()   # eng_cmds: words separated by \x1f, first resolved
all_names=()               # every engine in engines.conf, in file order
declare -A known=()
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line%%$'\r'}"
  [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
  [[ "$line" == *=* ]] || die "engines.conf: bad line '$line'"
  name="${line%%=*}"; name="${name//[[:space:]]/}"; cmd="${line#*=}"
  [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || die "engines.conf: bad engine name '$name'"
  known[$name]=1; all_names+=("$name")
  [[ -n "$engines_filter" && -z "${want[$name]:-}" ]] && continue
  read -ra words <<<"$cmd"
  [[ ${#words[@]} -gt 0 ]] || die "engines.conf: empty command for '$name'"
  exe="${words[0]}"
  if [[ "$exe" == */* ]]; then
    [[ "$exe" == /* ]] || exe="$ROOT/$exe"
    if [[ ! -x "$exe" ]]; then warn "engine '$name': '$exe' not found, skipping"; continue; fi
  else
    if ! exe="$(command -v "$exe")"; then warn "engine '$name': '${words[0]}' not in PATH, skipping"; continue; fi
  fi
  words[0]="$exe"
  eng_names+=("$name")
  eng_cmds+=("$(IFS=$'\x1f'; echo "${words[*]}")")
done <"$CONF"
for e in "${!want[@]}"; do
  [[ -n "${known[$e]:-}" ]] || die "unknown engine '$e' (not in bench/engines.conf)"
done
[[ ${#eng_names[@]} -gt 0 ]] || die "no runnable engines"
if [[ -n "$reftsv" && -z "$engines_filter" ]]; then
  warn "--reuse without --engines: every engine is measured, nothing is reused"
fi

# ---- benchmarks --------------------------------------------------------------
if [[ ${#specs[@]} -eq 0 ]]; then
  shopt -s nullglob
  for f in "$dir"/*.lua; do b="${f##*/}"; specs+=("${b%.lua}"); done
  shopt -u nullglob
  [[ ${#specs[@]} -gt 0 ]] || die "no *.lua benchmarks in $dir"
fi
bnames=() bfiles=() bargs=() bhash=()
for s in "${specs[@]}"; do
  n="${s%%:*}"; a=""
  [[ "$s" == *:* ]] && a="${s#*:}"
  n="${n%.lua}"; n="${n##*/}"
  [[ -f "$dir/$n.lua" ]] || die "benchmark '$n' not found ($dir/$n.lua)"
  [[ -z "$a" || "$a" =~ ^[0-9]+$ ]] || die "size argument in '$s' must be an integer"
  h="$(sha256sum "$dir/$n.lua")"
  bnames+=("$n${a:+:$a}"); bfiles+=("$dir/$n.lua"); bargs+=("$a"); bhash+=("${h:0:16}")
done

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# argv for engine i, benchmark j
argv_for() {
  local - IFS=$'\x1f'
  set -f
  # shellcheck disable=SC2206 # intentional split on \x1f
  argv=(${eng_cmds[$1]} "${bfiles[$2]}")
  [[ -n "${bargs[$2]}" ]] && argv+=("${bargs[$2]}")
  return 0
}

# Run engine i on benchmark j. Sets: st (exit status), us (wall time in
# microseconds), outl (stdout lines). Stdout/stderr in $tmp/o, $tmp/e.
# In --check mode runs under GNU time (if present) to record peak RSS.
run1() {
  argv_for "$1" "$2"
  local t0 t1
  if [[ $check -eq 1 && -n "$TIMEBIN" ]]; then
    "$TIMEBIN" -f %M -o "$tmp/rss" "${argv[@]}" >"$tmp/o" 2>"$tmp/e" </dev/null && st=0 || st=$?
    us=0
  else
    t0=${EPOCHREALTIME/[.,]/}
    "${argv[@]}" >"$tmp/o" 2>"$tmp/e" </dev/null && st=0 || st=$?
    t1=${EPOCHREALTIME/[.,]/}
    us=$((t1 - t0))
  fi
  mapfile -t outl <"$tmp/o"
}

# Sets p to the problem with the last run1, or empty if it is OK.
problem() {
  p=""
  if [[ $st -ne 0 ]]; then p="exit status $st"
  elif [[ ${#outl[@]} -ne 1 || -z "${outl[0]}" ]]; then p="must print exactly one non-empty line"
  elif [[ "${outl[0]}" == *$'\t'* ]]; then p="output must not contain tabs"
  fi
}

fail_detail() {  # print captured output/stderr of the last run1
  head -n 5 "$tmp/o" | sed 's/^/    stdout: /' >&2
  head -n 20 "$tmp/e" | sed 's/^/    stderr: /' >&2
}

secs() { printf '%d.%03d' $(($1 / 1000000)) $(($1 / 1000 % 1000)); }

# With --reuse: the output line and file hash REF recorded for each benchmark,
# so a measured engine is checked against them right away.
declare -A refout=() refhash=()
if [[ -n "$reftsv" ]]; then
  while IFS=$'\t' read -r b h o; do refhash[$b]="$h" refout[$b]="$o"; done \
    < <("$LUA" "$REPORT" outputs "$reftsv") || die "could not read $reftsv"
fi

# ---- run ---------------------------------------------------------------------
# Every run is timed and its output verified. Each round runs every engine
# once (engines interleaved, so a transient disturbance hits one sample of
# each engine instead of all samples of one). In the first round the first
# engine's output becomes the reference for the others. One untimed round
# before the first benchmark warms the CPU up.
nb=${#bnames[@]} ne=${#eng_names[@]}
if [[ $check -eq 1 ]]; then
  echo "== checking $nb benchmarks x $ne engines: ${eng_names[*]}" >&2
  nrounds=1
else
  echo "== $nb benchmarks x $ne engines (${eng_names[*]}), cpu $cpu, min of $runs" \
       "runs${reftsv:+; other engines reused from $reuse}" >&2
  nrounds=$runs
fi
raw="$tmp/raw.tsv"
: >"$raw"
fail=0
for j in "${!bnames[@]}"; do
  b="${bnames[$j]}"
  ref="" refeng="" bfail=0 rssmax=0 rsseng=""
  if [[ -n "$reftsv" ]]; then
    if [[ -z "${refhash[$b]:-}" ]]; then
      warn "$reuse has no numbers for '$b'"
    elif [[ "${refhash[$b]}" != "${bhash[$j]}" ]]; then
      die "refusing to reuse $reuse: $b changed since it was recorded" \
          "(file hash ${refhash[$b]}, now ${bhash[$j]}); re-record $reuse with a full run"
    else
      ref="${refout[$b]}" refeng="$reuse"
    fi
  fi
  declare -A times=() best=()
  r0=0
  [[ $j -eq 0 && $check -eq 0 ]] && r0=-1
  for ((r = r0; r < nrounds; r++)); do
    for i in "${!eng_names[@]}"; do
      e="${eng_names[$i]}"
      run1 "$i" "$j"
      problem
      if [[ -n "$p" ]]; then
        echo "FAIL: $b on $e: $p" >&2
        fail_detail; bfail=1; continue
      fi
      if [[ -z "$refeng" ]]; then
        ref="${outl[0]}" refeng="$e"
      elif [[ "${outl[0]}" != "$ref" ]]; then
        echo "FAIL: $b: output MISMATCH" >&2
        echo "    $refeng: $ref" >&2
        echo "    $e: ${outl[0]}" >&2
        bfail=1; continue
      fi
      [[ $r -eq $r0 && -s "$tmp/e" ]] && warn "$b on $e wrote to stderr: $(head -c 200 "$tmp/e")"
      if [[ $check -eq 1 && -n "$TIMEBIN" ]]; then
        mapfile -t rr <"$tmp/rss"   # peak RSS in KiB
        if [[ ${#rr[@]} -gt 0 && "${rr[-1]}" =~ ^[0-9]+$ && ${rr[-1]} -gt $rssmax ]]; then
          rssmax=${rr[-1]} rsseng="$e"
        fi
      fi
      if [[ $r -ge 0 ]]; then
        times[$i]+="${times[$i]:+ }$us"
        [[ -z "${best[$i]:-}" || $us -lt ${best[$i]} ]] && best[$i]=$us
      fi
    done
    [[ $bfail -eq 0 ]] || break
  done
  if [[ $check -eq 1 ]]; then
    if [[ $bfail -eq 0 ]]; then
      rssinfo=""
      [[ -n "$rsseng" ]] && rssinfo="  (peak RSS $((rssmax / 1024)) MiB, $rsseng)"
      printf '  %-16s ok  %s%s\n' "$b" "$ref" "$rssinfo" >&2
    fi
    fail=$((fail | bfail)); unset times best; continue
  fi
  [[ $bfail -eq 0 ]] || die "$b failed; no results written"
  line="$(printf '%2d/%d %-13s' $((j + 1)) "$nb" "$b")"
  for i in "${!eng_names[@]}"; do
    printf '%s\t%s\t%s\t%s\t%s\n' "$b" "${eng_names[$i]}" "${bhash[$j]}" "$ref" \
      "${times[$i]}" >>"$raw"
    line+="  ${eng_names[$i]} $(secs "${best[$i]}")"
  done
  echo "$line" >&2
  unset times best
done
if [[ $check -eq 1 ]]; then
  [[ $fail -eq 0 ]] || die "verification failed"
  echo "== all outputs verified ($(secs $((${EPOCHREALTIME/[.,]/} - T0))) s)" >&2
  exit 0
fi

# ---- results -----------------------------------------------------------------
mkdir -p "$RESULTS"
sysread() { cat "$1" 2>/dev/null || echo unknown; }
cpufreq="/sys/devices/system/cpu/cpu$cpu/cpufreq"
tsv="$RESULTS/$label.tsv"
{
  echo "# label: $label"
  echo "# date: $(date -Iseconds)"
  echo "# commit: $commit"
  echo "# dirty: $dirty"
  echo "# kernel: $(uname -sr)"
  echo "# cpu_model: $(sed -n 's/^model name[[:space:]]*: //p' /proc/cpuinfo | head -n 1)"
  echo "# pinned_cpu: $cpu"
  echo "# governor: $(sysread "$cpufreq/scaling_governor")"
  echo "# epp: $(sysread "$cpufreq/energy_performance_preference")"
  echo "# no_turbo: $(sysread /sys/devices/system/cpu/intel_pstate/no_turbo)"
  echo "# loadavg_at_end: $(cut -d' ' -f1-3 /proc/loadavg)"
  echo "# gcc: $(gcc --version 2>/dev/null | head -n 1 || echo none)"
  echo "# luajit: $(luajit -v 2>/dev/null | head -n 1 || echo none)"
  echo "# stock_commit: $(sysread "$BENCH/.build/lua-stock.commit")"
  echo "# runs: $runs"
  echo "# timing: min of $runs runs per engine, engines interleaved per round, every run verified"
  [[ -n "$reftsv" ]] && echo "# reused_from: $reuse ($reftsv)"
  for i in "${!eng_names[@]}"; do
    echo "# engine_${eng_names[$i]}: ${eng_cmds[$i]//$'\x1f'/ }"
  done
  "$LUA" "$REPORT" rows "$raw" "$(IFS=,; echo "${all_names[*]}")" "$runs" ${reftsv:+"$reftsv"}
} >"$tmp/out.tsv" || die "could not assemble results"
mv "$tmp/out.tsv" "$tsv"

"$LUA" "$REPORT" md "$tsv" >"$RESULTS/$label.md"
echo >&2
cat "$RESULTS/$label.md"
echo >&2
echo "results: $tsv" >&2
echo "         $RESULTS/$label.md" >&2
echo "total wall time: $(secs $((${EPOCHREALTIME/[.,]/} - T0))) s" >&2
