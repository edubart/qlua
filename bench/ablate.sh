#!/usr/bin/env bash
# Ablation: what each specialized JIT mechanism buys, benchmark by benchmark.
#
#   bench/ablate.sh [--runs N] [--cpu C] [--only v1,v2] [--out FILE] [bench ...]
#   bench/ablate.sh --report FILE...   (report of earlier runs' raw files)
#
# For every benchmark of bench/*.lua and bench/held/*.lua (or the names
# given), runs './lua' with everything on ('all') and once per variant with
# one mechanism off, counting user-mode cycles ('perf stat -e cycles:u',
# the cpu_core line on hybrid CPUs), min of N runs (default 3), pinned to
# CPU C (default 12). Every run's output must equal the 'all' output.
# Variants are run-time switches (LUA_JIT_OFF=name)
# or ablation builds (compile-time -D switches or make variables, built here
# from the working tree into bench/.build/ablate/NAME/lua; rebuilt when a
# source changed).
# Prints, per variant: geomean gain per suite (cycles off / cycles on - 1:
# positive = the mechanism helps), and the benchmarks moving by more than
# 3%. Raw cycles go to FILE (default bench/.build/ablate/cycles.tsv).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ABL="$ROOT/bench/.build/ablate"
runs=3 cpu=12 only="" out="$ABL/cycles.tsv" report=0
names=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --runs) runs="$2"; shift 2 ;;
    --cpu) cpu="$2"; shift 2 ;;
    --only) only="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --report) report=1; shift ;;
    -h|--help) sed -n '2,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --*) echo "ablate.sh: unknown option $1" >&2; exit 2 ;;
    *) names+=("$1"); shift ;;
  esac
done
# variant name | kind (env/build) | LUA_JIT_OFF value, env assignment, or
# -D flags and make variables (VAR=value)
VARIANTS=(
  "t2|env|LUA_JIT_OFF=t2"
  "t2spill|build|-DJIT_ABL_NOT2SPILL"
  "t2grow|build|-DJIT_ABL_NOT2GROW"
  "t2bi|build|-DJIT_ABL_NOT2BI"
  "t2inl|build|-DJIT_ABL_NOT2INL"
  "intr|env|LUA_JIT_OFF=intr"
  "intr2|env|LUA_JIT_OFF=intr2"
  "selfcall|env|LUA_JIT_OFF=selfcall"
  "vararg|env|LUA_JIT_OFF=vararg"
  "eqk|env|LUA_JIT_OFF=eqk"
  "ncache|build|-DJIT_ABL_NONCACHE"
  "class|build|-DJIT_ABL_NOCLASS"
  "array|build|-DJIT_ABL_NOARRAY"
  "rpmalloc|build|RPMALLOC=0"
  "strself|build|-DJIT_ABL_NOSTRSELF"
  "newkey|build|-DJIT_ABL_NONEWKEY"
  "retbase|build|-DJIT_ABL_NORETBASE"
  "strsub|build|-DJIT_ABL_NOSTRSUB"
  "misc|build|-DJIT_ABL_NOMISC"
  "math|build|-DJIT_ABL_NOMATH"
  "fwd|build|-DJIT_ABL_NOFWD"
  "iter|build|-DJIT_ABL_NOITER"
  "condback|build|-DJIT_ABL_NOCONDBACK"
  "hashint|build|-DJIT_ABL_NOHASHINT"
)
if [[ -n "$only" ]]; then
  sel=()
  for v in "${VARIANTS[@]}"; do [[ ",$only," == *",${v%%|*},"* ]] && sel+=("$v"); done
  VARIANTS=("${sel[@]}")
fi

if [[ $report -eq 0 ]]; then
command -v perf >/dev/null || { echo "ablate.sh: perf not found" >&2; exit 1; }
[[ -x "$ROOT/lua" ]] || { echo "ablate.sh: build ./lua first" >&2; exit 1; }

# ---- ablation builds -----------------------------------------------------------
mkdir -p "$ABL"
srcs=( "$ROOT"/*.c "$ROOT"/*.h "$ROOT"/makefile "$ROOT"/ljitgen.lua "$ROOT"/rpmalloc/* )
for v in "${VARIANTS[@]}"; do
  IFS='|' read -r name kind arg <<<"$v"
  [[ "$kind" == build ]] || continue
  d="$ABL/$name"
  mkdir -p "$d/rpmalloc"
  for f in "${srcs[@]}"; do  # copy only what changed (make sees the dates)
    b="${f#"$ROOT"/}"
    [[ "$b" == ljit_stencils.h ]] && continue  # generated
    cmp -s "$f" "$d/$b" || cp -p "$f" "$d/$b"
  done
  for f in "$d"/*.c "$d"/*.h; do  # sources deleted from the tree (the
    b="${f##*/}"                    # makefile finds ljit files by wildcard)
    [[ -e "$ROOT/$b" || "$b" == ljit_stencils.h ]] || rm -f "$f" "$d/${b%.*}".{o,d,base.o,base.d}
  done
  cflags="" mvars=()
  for w in $arg; do
    case "$w" in -*) cflags+=" $w" ;; *=*) mvars+=("$w") ;; esac
  done
  echo "== build $name ($arg)" >&2
  timeout 300 make -s -C "$d" -j8 MYCFLAGS="-std=c99 -DLUA_USE_LINUX$cflags" \
    ${mvars[@]+"${mvars[@]}"} \
    >"$d/build.log" 2>&1 || { echo "build $name FAILED, see $d/build.log" >&2; exit 1; }
done

# ---- benchmarks ------------------------------------------------------------------
files=()
if [[ ${#names[@]} -eq 0 ]]; then
  files=( "$ROOT"/bench/*.lua "$ROOT"/bench/held/*.lua )
else
  for n in "${names[@]}"; do
    if [[ -f "$ROOT/bench/$n.lua" ]]; then files+=("$ROOT/bench/$n.lua")
    elif [[ -f "$ROOT/bench/held/$n.lua" ]]; then files+=("$ROOT/bench/held/$n.lua")
    else echo "ablate.sh: no benchmark $n" >&2; exit 1; fi
  done
fi

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
. "$ROOT/bench/lib/cpulock.sh"; cpulock bench
taskset -pc "$cpu" $$ >/dev/null

# min cycles of $runs runs of: env ASSIGN BIN FILE; output must equal $ref
measure() {  # bin assign file -> sets cyc, outp
  local bin="$1" asg="$2" f="$3" r c best=""
  for ((r = 0; r < runs; r++)); do
    env -u LUA_JIT -u LUA_JIT_OFF -u LUA_JIT_THRESHOLD -u LUA_JIT_STRESS \
      -u LUA_JIT_STATS -u LUA_JIT_DUMP \
      $asg timeout 20 perf stat -x, -e cycles:u -o "$tmp/perf" "$bin" "$f" >"$tmp/o" 2>"$tmp/e" ||
      { echo "FAIL: $asg $bin $f" >&2; head -5 "$tmp/e" >&2; exit 1; }
    c="$(awk -F, '/cpu_core\/cycles/ || /^[0-9]+,,cycles/ {print $1}' "$tmp/perf" | head -n1)"
    [[ "$c" =~ ^[0-9]+$ ]] || { echo "FAIL: no cycle count for $f" >&2; cat "$tmp/perf" >&2; exit 1; }
    [[ -z "$best" || $c -lt $best ]] && best=$c
  done
  cyc=$best; outp="$(cat "$tmp/o")"
}

T0=$SECONDS
: >"$out"
measure "$ROOT/lua" "" "${files[0]}"  # (untimed: wakes the CPU up)
for f in "${files[@]}"; do
  suite=core; [[ "$f" == */held/* ]] && suite=ext
  b="${f##*/}"; b="${b%.lua}"
  measure "$ROOT/lua" "" "$f"; ref="$outp" base=$cyc
  for v in "${VARIANTS[@]}"; do
    IFS='|' read -r name kind arg <<<"$v"
    if [[ "$kind" == build ]]; then measure "$ABL/$name/lua" "" "$f"
    else measure "$ROOT/lua" "$arg" "$f"; fi
    [[ "$outp" == "$ref" ]] || { echo "FAIL: $b with $name off: output differs" >&2;
                               echo "  all: $ref" >&2; echo "  off: $outp" >&2; exit 1; }
    printf '%s\t%s\t%s\t%s\n' "$suite" "$b" "$name" "$cyc" >>"$out"
  done
  measure "$ROOT/lua" "" "$f"  # 'all' again, after the variants: min of both
  [[ $cyc -lt $base ]] && base=$cyc
  printf '%s\t%s\t%s\t%s\n' "$suite" "$b" all "$base" >>"$out"
  printf '%-12s all %6dM\n' "$b" $((base / 1000000)) >&2
done

fi  # (not --report)

# ---- report ----------------------------------------------------------------------
if [[ $report -eq 0 ]]; then
  echo "ablation: $((SECONDS - T0)) s, min of $runs runs, cpu $cpu; raw cycles in $out"
  set -- "$out"
else
  set -- "${names[@]}"
fi
echo "gain = cycles(mechanism off) / cycles(all on) - 1, geomean per suite; movers > 3%"
order="$(printf '%s\n' "${VARIANTS[@]}" | cut -d'|' -f1 | tr '\n' ' ')"
awk -F'\t' -v order="$order" '
  $3 == "all" { base[$1 SUBSEP $2] = $4; next }
  { off[$3 SUBSEP $1 SUBSEP $2] = $4; bench[$1 SUBSEP $2] = 1 }
  END {
    printf "| off | core geomean | ext geomean | benchmarks moving > 3%% |\n"
    printf "|:---|---:|---:|:---|\n"
    n = split(order, vs, " ")
    for (i = 1; i <= n; i++) {
      v = vs[i]; so = 0; no = 0; sh = 0; nh = 0; mv = ""
      for (k in bench) {
        split(k, p, SUBSEP)
        if (!((v SUBSEP k) in off)) continue
        r = off[v SUBSEP k] / base[k]
        if (p[1] == "core" || p[1] == "orig") { so += log(r); no++ } else { sh += log(r); nh++ }
        if (r > 1.03 || r < 0.97)
          mv = mv sprintf("%s%s %+.0f%%", (mv == "" ? "" : ", "), p[2], (r - 1) * 100)
      }
      printf "| %s | %s | %s | %s |\n", v,
        no ? sprintf("%+.1f%%", (exp(so / no) - 1) * 100) : "-",
        nh ? sprintf("%+.1f%%", (exp(sh / nh) - 1) * 100) : "-", mv
    }
  }' "$@"
