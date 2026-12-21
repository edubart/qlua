#!/usr/bin/env bash
# Benchmark runner. See bench/README.md.
#
#   bench/run.sh [--label L] [--runs N] [--engines a,b] [--reuse REF]
#                [--suite S]... [--jobs N] [--cpus LIST] [--cpu C]
#                [--metric wall|cycles] [--dir DIR] [--check] [bench[:N] ...]
#   bench/run.sh --compare LABEL_A LABEL_B
#
# Suites: core = bench/*.lua, ext = bench/held/*.lua, validation =
# bench/validation/*.lua, all = the three; default core + ext. Only when
# asked for by name: fresh = bench/fresh/*.lua, sealed = bench/sealed/*.lua
# (never read, profiled or tuned against, as validation). A bench may be
# named 'suite/name[:N]'. --dir DIR: one suite named after DIR instead.
# Each benchmark runs --runs rounds (default 3); a round runs every engine
# once. Every run is verified: exit status 0 and one output line, identical
# across engines and runs, or the whole run aborts. Reports the MIN per
# engine. --jobs N (default 4): N benchmarks at a time, each pinned to its
# own physical P-core (--cpus, default 2,4,6,12,14,0,8,10; --cpu C = --jobs 1
# on C). --metric cycles (default): user-mode cycles (and instructions) per
# run are recorded besides wall time, and ratios use cycles; wall: time only.
# --check: one untimed round, prints outputs and peak RSS.
# --reuse REF: engines not selected by --engines are not run; their numbers
# come from bench/results/REF.tsv (refused if a benchmark file changed since).
# Results: bench/results/L.tsv and bench/results/L.md. --compare: speedups.
set -euo pipefail

T0=${EPOCHREALTIME/[.,]/}
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BENCH="$ROOT/bench"
RESULTS="${BENCH_RESULTS:-$BENCH/results}"   # (quick.sh sets both)
CONF="${BENCH_CONF:-$BENCH/engines.conf}"
LUA="$BENCH/.build/lua-stock"
REPORT="$BENCH/lib/report.lua"
RUNPERF="$BENCH/.build/runperf"
DEFAULT_CPUS="2,4,6,12,14,0,8,10"   # one logical CPU per physical P-core;
                                    # 5.7 GHz cores first, 6.0 GHz (8, 10) last

die() { echo "run.sh: ERROR: $*" >&2; exit 1; }
warn() { echo "run.sh: warning: $*" >&2; }
usage() { sed -n '2,24p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

ensure_stock() {
  if [[ ! -x "$LUA" ]]; then
    "$BENCH/build-engines.sh" >/dev/null || die "could not build bench/.build/lua-stock"
  fi
}

# bench/.build/runperf (cycle counter), rebuilt when its source changes
ensure_runperf() {
  local src="$BENCH/lib/runperf.c"
  if [[ ! -x "$RUNPERF" || "$src" -nt "$RUNPERF" ]]; then
    mkdir -p "$BENCH/.build"
    ${CC:-cc} -O2 -o "$RUNPERF" "$src" 2>/dev/null || return 1
  fi
}

# LABEL or path -> results TSV path
resolve_tsv() {
  if [[ -f "$1" ]]; then echo "$1"
  elif [[ -f "$RESULTS/$1.tsv" ]]; then echo "$RESULTS/$1.tsv"
  else die "no results for '$1' (looked for '$1' and $RESULTS/$1.tsv)"
  fi
}

label="" runs=3 engines_filter="" cpus="" dir="" check=0 reuse="" jobs="" metric=cycles
specs=() suites=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --label) label="${2:?--label needs a value}"; shift 2 ;;
    --runs) runs="${2:?--runs needs a value}"; shift 2 ;;
    --engines) engines_filter="${2:?--engines needs a value}"; shift 2 ;;
    --reuse) reuse="${2:?--reuse needs a value}"; shift 2 ;;
    --cpu) cpus="${2:?--cpu needs a value}"; jobs="${jobs:-1}"; shift 2 ;;
    --cpus) cpus="${2:?--cpus needs a value}"; shift 2 ;;
    --jobs|-j) jobs="${2:?--jobs needs a value}"; shift 2 ;;
    --metric) metric="${2:?--metric needs a value}"; shift 2 ;;
    --suite) IFS=',' read -ra ss <<<"${2:?--suite needs a value}"; suites+=("${ss[@]}"); shift 2 ;;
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

. "$BENCH/lib/cpulock.sh"; cpulock bench   # P-cores: one benchmark run at a time
jobs="${jobs:-4}"
cpus="${cpus:-$DEFAULT_CPUS}"
[[ "$runs" =~ ^[1-9][0-9]*$ ]] || die "--runs must be a positive integer"
[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || die "--jobs must be a positive integer"
[[ "$cpus" =~ ^[0-9]+(,[0-9]+)*$ ]] || die "--cpus/--cpu must be CPU numbers separated by commas"
[[ "$metric" == wall || "$metric" == cycles ]] || die "--metric must be 'wall' or 'cycles'"
IFS=',' read -ra cpulist <<<"$cpus"
if [[ $jobs -gt ${#cpulist[@]} ]]; then
  warn "--jobs $jobs but only ${#cpulist[@]} CPUs (${cpus}): using --jobs ${#cpulist[@]}"
  jobs=${#cpulist[@]}
fi
cpulist=("${cpulist[@]:0:$jobs}")
command -v taskset >/dev/null || die "taskset not found in PATH"
command -v sha256sum >/dev/null || die "sha256sum not found in PATH"
ensure_stock
cd "$ROOT"
reftsv=""
[[ -n "$reuse" ]] && reftsv="$(resolve_tsv "$reuse")"

if [[ "$metric" == cycles && $check -eq 0 ]]; then
  if ! ensure_runperf; then
    warn "could not build bench/lib/runperf.c: --metric cycles degrades to wall time"
    metric=wall
  else
    probe="$(taskset -c "${cpulist[0]}" "$RUNPERF" /dev/stdout true </dev/null 2>/dev/null || true)"
    if [[ ! "$probe" =~ ^[0-9]+\ [0-9]+\ [0-9]+ ]]; then
      warn "cannot read cycle counters (perf_event_paranoid is" \
           "$(cat /proc/sys/kernel/perf_event_paranoid 2>/dev/null || echo ?);" \
           "needs <= 2): --metric cycles degrades to wall time"
      metric=wall
    fi
  fi
fi

dirty=no
git diff --quiet HEAD -- 2>/dev/null || dirty=yes
commit="$(git rev-parse --short HEAD)"
label="${label:-$commit}"
[[ "$label" =~ ^[A-Za-z0-9._-]+$ ]] || die "label must match [A-Za-z0-9._-]+"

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

# ---- suites and benchmarks -----------------------------------------------------
declare -A sdir=([core]="$BENCH" [ext]="$BENCH/held" [validation]="$BENCH/validation"
                [fresh]="$BENCH/fresh" [sealed]="$BENCH/sealed")
snames=()   # selected suites, in order
if [[ -n "$dir" ]]; then
  [[ ${#suites[@]} -eq 0 ]] || die "--dir and --suite are exclusive"
  [[ -d "$dir" ]] || die "benchmark dir '$dir' does not exist"
  dir="$(cd "$dir" && pwd)"
  if [[ "$dir" == "$BENCH" ]]; then s=core
  else s="${dir##*/}"; [[ "$s" =~ ^[A-Za-z0-9._-]+$ ]] || s=custom
  fi
  sdir[$s]="$dir"; snames=("$s")
else
  [[ ${#suites[@]} -gt 0 ]] || suites=(core ext)
  for s in "${suites[@]}"; do
    case "$s" in
      all) snames+=(core ext validation) ;;
      core|ext|validation|fresh|sealed) snames+=("$s") ;;
      *) die "unknown suite '$s' (core, ext, validation, all, fresh, sealed)" ;;
    esac
  done
fi
declare -A sseen=(); ss=()
for s in "${snames[@]}"; do [[ -n "${sseen[$s]:-}" ]] || { sseen[$s]=1; ss+=("$s"); }; done
snames=("${ss[@]}")

if [[ ${#specs[@]} -eq 0 ]]; then
  shopt -s nullglob
  for s in "${snames[@]}"; do
    d="${sdir[$s]}" n0=${#specs[@]}
    if [[ ! -d "$d" ]]; then
      [[ ${#snames[@]} -eq 1 || "$s" == core ]] && die "suite '$s': no directory $d"
      continue  # an optional suite that has not landed yet
    fi
    for f in "$d"/*.lua; do b="${f##*/}"; specs+=("$s/${b%.lua}"); done
    [[ ${#specs[@]} -gt $n0 ]] || warn "suite '$s': no *.lua benchmarks in $d"
  done
  shopt -u nullglob
  [[ ${#specs[@]} -gt 0 ]] || die "no benchmarks"
fi
bnames=() bsuites=() bfiles=() bargs=() bhash=()
for s in "${specs[@]}"; do
  n="${s%%:*}"; a=""
  [[ "$s" == *:* ]] && a="${s#*:}"
  n="${n%.lua}"
  [[ -z "$a" || "$a" =~ ^[0-9]+$ ]] || die "size argument in '$s' must be an integer"
  su=""
  if [[ "$n" == */* ]]; then
    su="${n%%/*}"; n="${n##*/}"
    [[ -n "${sdir[$su]:-}" ]] || die "unknown suite '$su' in '$s'"
  else
    for x in "${snames[@]}" core ext validation fresh sealed; do
      if [[ -f "${sdir[$x]}/$n.lua" ]]; then su="$x"; break; fi
    done
    [[ -n "$su" ]] || die "benchmark '$n' not found in suites ${snames[*]}"
  fi
  f="${sdir[$su]}/$n.lua"
  [[ -f "$f" ]] || die "benchmark '$n' not found ($f)"
  h="$(sha256sum "$f")"
  bnames+=("$n${a:+:$a}"); bsuites+=("$su"); bfiles+=("$f"); bargs+=("$a"); bhash+=("${h:0:16}")
done

tmp="$(mktemp -d)"
pids=()
cleanup() {
  local p
  for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; done
  rm -rf "$tmp"
}
trap cleanup EXIT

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
# microseconds), cyc and ins (cycles:u, instructions:u, or NA), outl (stdout
# lines). Files in $W (the worker's directory): o, e (stdout, stderr), rss.
# In --check mode runs under GNU time (if present) to record peak RSS.
run1() {
  argv_for "$1" "$2"
  local t0 t1 pr
  cyc=NA ins=NA
  if [[ $check -eq 1 && -n "$TIMEBIN" ]]; then
    "$TIMEBIN" -f %M -o "$W/rss" "${argv[@]}" >"$W/o" 2>"$W/e" </dev/null && st=0 || st=$?
    us=0
  elif [[ "$metric" == cycles ]]; then
    "$RUNPERF" "$W/perf" "${argv[@]}" >"$W/o" 2>"$W/e" </dev/null && st=0 || st=$?
    read -r us cyc ins pr <"$W/perf" || { us=0 cyc=NA ins=NA; }
  else
    t0=${EPOCHREALTIME/[.,]/}
    "${argv[@]}" >"$W/o" 2>"$W/e" </dev/null && st=0 || st=$?
    t1=${EPOCHREALTIME/[.,]/}
    us=$((t1 - t0))
  fi
  mapfile -t outl <"$W/o"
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
  head -n 5 "$W/o" | sed 's/^/    stdout: /' >&2
  head -n 20 "$W/e" | sed 's/^/    stderr: /' >&2
}

secs() { printf '%d.%03d' $(($1 / 1000000)) $(($1 / 1000 % 1000)); }

# With --reuse: the output line and file hash REF recorded for each benchmark
# (key 'suite/bench'), so a measured engine is checked against them right away.
declare -A refout=() refhash=()
if [[ -n "$reftsv" ]]; then
  while IFS=$'\t' read -r s b h o; do refhash[$s/$b]="$h" refout[$s/$b]="$o"; done \
    < <("$LUA" "$REPORT" outputs "$reftsv") || die "could not read $reftsv"
fi

# ---- run ---------------------------------------------------------------------
# Every run is timed and its output verified. Each round runs every engine
# once (engines interleaved, so a transient disturbance hits one sample of
# each engine instead of all samples of one). In the first round the first
# engine's output becomes the reference for the others. The first benchmark
# on each CPU gets one untimed round before, to wake the core up.
#
# bench1 J WARM: benchmark J, in the worker directory $W (already pinned).
# Writes $W/raw (rows for report.lua), $W/msg (progress line or failures,
# printed by the parent); returns 1 on failure.
bench1() {
  local j=$1 warm=$2 b="${bnames[$1]}" su="${bsuites[$1]}"
  local ref="" refeng="" bfail=0 rssmax=0 rsseng="" r r0=0 i e line
  local -A times=() best=() cycs=() inss=()
  : >"$W/raw"
  if [[ -n "$reftsv" ]]; then
    if [[ -z "${refhash[$su/$b]:-}" ]]; then
      warn "$reuse has no numbers for '$su/$b'"
    elif [[ "${refhash[$su/$b]}" != "${bhash[$j]}" ]]; then
      echo "run.sh: ERROR: refusing to reuse $reuse: $su/$b changed since it was recorded" \
           "(file hash ${refhash[$su/$b]}, now ${bhash[$j]}); re-record $reuse with a full run" >&2
      return 1
    else
      ref="${refout[$su/$b]}" refeng="$reuse"
    fi
  fi
  [[ $warm -eq 1 && $check -eq 0 ]] && r0=-1
  for ((r = r0; r < nrounds; r++)); do
    for i in "${!eng_names[@]}"; do
      e="${eng_names[$i]}"
      run1 "$i" "$j"
      problem
      if [[ -n "$p" ]]; then
        echo "FAIL: $su/$b on $e: $p" >&2
        fail_detail; bfail=1; continue
      fi
      if [[ -z "$refeng" ]]; then
        ref="${outl[0]}" refeng="$e"
      elif [[ "${outl[0]}" != "$ref" ]]; then
        echo "FAIL: $su/$b: output MISMATCH" >&2
        echo "    $refeng: $ref" >&2
        echo "    $e: ${outl[0]}" >&2
        bfail=1; continue
      fi
      [[ $r -eq $r0 && -s "$W/e" ]] && warn "$su/$b on $e wrote to stderr: $(head -c 200 "$W/e")"
      if [[ $check -eq 1 && -n "$TIMEBIN" ]]; then
        mapfile -t rr <"$W/rss"   # peak RSS in KiB
        if [[ ${#rr[@]} -gt 0 && "${rr[-1]}" =~ ^[0-9]+$ && ${rr[-1]} -gt $rssmax ]]; then
          rssmax=${rr[-1]} rsseng="$e"
        fi
      fi
      if [[ $r -ge 0 ]]; then
        times[$i]+="${times[$i]:+ }$us"
        cycs[$i]+="${cycs[$i]:+ }$cyc"
        inss[$i]+="${inss[$i]:+ }$ins"
        [[ -z "${best[$i]:-}" || $us -lt ${best[$i]} ]] && best[$i]=$us
      fi
    done
    [[ $bfail -eq 0 ]] || break
  done
  if [[ $check -eq 1 ]]; then
    if [[ $bfail -eq 0 ]]; then
      local rssinfo=""
      [[ -n "$rsseng" ]] && rssinfo="  (peak RSS $((rssmax / 1024)) MiB, $rsseng)"
      printf '  %-24s ok  %s%s\n' "$su/$b" "$ref" "$rssinfo" >"$W/msg"
    fi
    return $bfail
  fi
  if [[ $bfail -ne 0 ]]; then
    echo "run.sh: ERROR: $su/$b failed; no results written" >&2
    return 1
  fi
  line="$(printf '%-24s' "$su/$b")"
  for i in "${!eng_names[@]}"; do
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$b" "${eng_names[$i]}" "${bhash[$j]}" "$ref" \
      "${times[$i]}" "$su" "${cycs[$i]}" "${inss[$i]}" >>"$W/raw"
    line+="  ${eng_names[$i]} $(secs "${best[$i]}")"
  done
  echo "$line" >"$W/msg"
}

nb=${#bnames[@]} ne=${#eng_names[@]}
if [[ $check -eq 1 ]]; then
  echo "== checking $nb benchmarks x $ne engines: ${eng_names[*]}; suites ${snames[*]};" \
       "$jobs jobs" >&2
  nrounds=1
else
  echo "== $nb benchmarks x $ne engines (${eng_names[*]}); suites ${snames[*]};" \
       "$jobs jobs on cpus ${cpulist[*]}; metric $metric; min of $runs" \
       "runs${reftsv:+; other engines reused from $reuse}" >&2
  nrounds=$runs
fi

# Scheduler: benchmark j runs in a subshell pinned to a free CPU of cpulist;
# at most $jobs at a time. Benchmarks start in order; results are printed as
# they complete and assembled in order.
fail=0 done_n=0
declare -A slot_of=() warmed=()   # pid -> slot index; slot -> 1 once warm
free=()
for ((k = 0; k < jobs; k++)); do free+=("$k"); done
reap() {  # wait for one job; print its message; free its slot
  local pid st=0 sl jj
  wait -n -p pid "${pids[@]}" && st=0 || st=$?
  sl="${slot_of[$pid]}" jj="${job_of[$pid]}"
  unset "slot_of[$pid]" "job_of[$pid]"
  local np=() x
  for x in "${pids[@]}"; do [[ $x -ne $pid ]] && np+=("$x"); done
  pids=("${np[@]}")
  free+=("$sl")
  done_n=$((done_n + 1))
  if [[ -s "$tmp/w$jj/msg" ]]; then
    if [[ $check -eq 1 ]]; then cat "$tmp/w$jj/msg" >&2
    else printf '%2d/%d %s\n' "$done_n" "$nb" "$(cat "$tmp/w$jj/msg")" >&2
    fi
  fi
  if [[ $st -ne 0 ]]; then
    fail=1
    if [[ $check -eq 0 ]]; then  # stop early: the run writes no results
      for x in "${pids[@]}"; do kill "$x" 2>/dev/null || true; done
      wait 2>/dev/null || true
      pids=()
      die "benchmark run failed; no results written"
    fi
  fi
}
declare -A job_of=()
for j in "${!bnames[@]}"; do
  while [[ ${#free[@]} -eq 0 ]]; do reap; done
  sl="${free[0]}"; free=("${free[@]:1}")
  warm=0
  [[ -z "${warmed[$sl]:-}" ]] && { warm=1; warmed[$sl]=1; }
  W="$tmp/w$j"; mkdir -p "$W"
  (
    taskset -pc "${cpulist[$sl]}" $BASHPID >/dev/null || { echo "could not pin to CPU ${cpulist[$sl]}" >&2; exit 1; }
    bench1 "$j" "$warm"
  ) &
  pids+=("$!"); slot_of[$!]="$sl"; job_of[$!]="$j"
done
while [[ ${#pids[@]} -gt 0 ]]; do reap; done

if [[ $check -eq 1 ]]; then
  [[ $fail -eq 0 ]] || die "verification failed"
  echo "== all outputs verified ($(secs $((${EPOCHREALTIME/[.,]/} - T0))) s)" >&2
  exit 0
fi
raw="$tmp/raw.tsv"
for j in "${!bnames[@]}"; do cat "$tmp/w$j/raw"; done >"$raw"

# ---- results -----------------------------------------------------------------
mkdir -p "$RESULTS"
sysread() { cat "$1" 2>/dev/null || echo unknown; }
cpufreq="/sys/devices/system/cpu/cpu${cpulist[0]}/cpufreq"
tsv="$RESULTS/$label.tsv"
{
  echo "# label: $label"
  echo "# date: $(date -Iseconds)"
  echo "# commit: $commit"
  echo "# dirty: $dirty"
  echo "# kernel: $(uname -sr)"
  echo "# cpu_model: $(sed -n 's/^model name[[:space:]]*: //p' /proc/cpuinfo | head -n 1)"
  echo "# pinned_cpu: $(IFS=,; echo "${cpulist[*]}")"
  echo "# jobs: $jobs"
  echo "# metric: $metric"
  echo "# suites: ${snames[*]}"
  echo "# governor: $(sysread "$cpufreq/scaling_governor")"
  echo "# epp: $(sysread "$cpufreq/energy_performance_preference")"
  echo "# no_turbo: $(sysread /sys/devices/system/cpu/intel_pstate/no_turbo)"
  echo "# loadavg_at_end: $(cut -d' ' -f1-3 /proc/loadavg)"
  echo "# gcc: $(gcc --version 2>/dev/null | head -n 1 || echo none)"
  echo "# luajit: $(luajit -v 2>/dev/null | head -n 1 || echo none)"
  echo "# stock_commit: $(sysread "$BENCH/.build/lua-stock.commit")"
  echo "# runs: $runs"
  echo "# timing: min of $runs runs per engine, engines interleaved per round, every run verified;" \
       "$jobs benchmarks at a time on cpus $(IFS=,; echo "${cpulist[*]}")" \
       "${metric/cycles/(cycles:u and instructions:u per run by bench/lib/runperf.c)}"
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
