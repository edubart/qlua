#!/usr/bin/env bash
# testes-jit/mutate.sh -- mutation testing of the JIT's guards (README.md).
#   mutate.sh [--only n1,n2|--match REGEX] [-j N] [--full] [--keep]
# Builds the 'mutate' config (release + -DLUAJ_MUTATE, gate.sh), lists its
# mutation points (LUA_JIT_MUTATE=list) and runs the checks once per point
# with that mutant active.  A mutant is CAUGHT when some check differs from
# stock Lua 5.5.1 (output or exit status, crash or timeout); a mutant no
# check catches SURVIVED: a guard no test needs, i.e. a hole in the tests.
# Checks, cheapest first, stopping at the first catch:
#   quick: asynchook.lua (asynchook.c linked against the mutate build;
#          hooks set the way a signal handler does) in thr0, exit and def
#          against its LUA_JIT=0 output -- first for the hook points
#          (names with hook/poll/gconly/protonly), last for the others --;
#          fuzz programs (every generator, few seeds) in modes thr0 and
#          spec0/specs1, then every cases/*.lua in thr0 and exit
#          (decision mutants, DECIDE below: decide.sh before all of these)
#   full (survivors of quick, or every mutant with --full), in parallel
#          chunks: more fuzz
#          seeds in thr0/exit/def/specs7, every case in def, and the
#          upstream testes files in thr0 and exit (pass/fail)
# One line per mutant ("CAUGHT name  by <check>" / "SURVIVED name"),
# a summary, exit status 1 if any mutant survived.  Mutants run in
# parallel (-j, default: CPUs of GATE_CPUS).  Work in .build/mutate-run/.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SRC=$(cd "$HERE/.." && pwd)
CPUS=${GATE_CPUS:-16-31}
J=$(taskset -c "$CPUS" nproc)
ONLY=; MATCH=; FULLALL=0; KEEP=0
QSEEDS=${MUT_QSEEDS:-40}     # quick: seeds per generator
FSEEDS=${MUT_FSEEDS:-400}    # full: seeds per generator
while [ $# -gt 0 ]; do
  case "$1" in
    --only) ONLY=${2//,/ }; shift ;;
    --match) MATCH=$2; shift ;;
    -j) J=$2; shift ;;
    --full) FULLALL=1 ;;
    --keep) KEEP=1 ;;
    -h|--help) sed -n 2,18p "$0"; exit 0 ;;
    *) echo "mutate: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
# Pre-existing guards whose mutant no test catches yet, each with the
# reason; they still run and are reported as KNOWN (not a failure).  A
# tier-S point may never be listed here.  Remove an entry once a test
# catches it (mutate.sh then says so).
KNOWN="
"
# Decision mutants: points whose mutant changes what the JIT decides, not
# how a program behaves (a property forced on, which only makes the JIT
# refuse more); caught when decide.sh's pinned decisions change.
DECIDE="t2.luaout.fake"
T0=$(date +%s%N)
STOCK=$SRC/bench/.build/lua-stock
[ -x "$STOCK" ] || { echo "mutate: no stock binary $STOCK (bench/build-engines.sh)"; exit 2; }
# ------------------------------------------------------------ build
"$HERE/gate.sh" --config mutate --mode thr0 --file math.lua > /dev/null 2>&1 ||
  { echo "mutate: building/smoke-testing the mutate config failed (testes-jit/gate.sh --config mutate --mode thr0 --file math.lua)"; exit 2; }
MB=$HERE/.build/mutate
W=$HERE/.build/mutate-run; rm -rf "$W"; mkdir -p "$W/ref" "$W/jit" "$W/prog" "$W/res"
ln -s "$STOCK" "$W/ref/lua"; ln -s "$MB/lua" "$W/jit/lua"
POINTS=$(LUA_JIT_MUTATE=list timeout 10 "$MB/lua" | awk '{print $1}' | sort -u)
if [ -n "$ONLY" ]; then
  for n in $ONLY; do echo "$POINTS" | grep -qx "$n" || { echo "mutate: no point '$n'"; exit 2; }; done
  POINTS=$(printf '%s\n' $ONLY)
fi
[ -n "$MATCH" ] && POINTS=$(echo "$POINTS" | grep -E "$MATCH")
NP=$(echo "$POINTS" | grep -c .)
[ "$NP" -gt 0 ] || { echo "mutate: no mutation points"; exit 2; }

# ------------------------------------------------------------ references
# fuzz programs (generated and run once by stock) and case outputs
GENS="spec table call t2 general str"
genref() {     # gen seed
  local g=$1 s=$2 f gf=fuzzgen_$1.lua; [ "$1" = general ] && gf=fuzzgen.lua
  f=$W/prog/$g-$s
  timeout 5 "$STOCK" "$HERE/$gf" "$s" 40 > "$f.lua" 2>/dev/null || { rm -f "$f.lua"; return; }
  (cd "$W/prog" && ulimit -S -s 1100 && : | env -i PATH="$W/ref:$PATH" LC_ALL=C timeout -k 1 5 lua "$g-$s.lua" > "$f.ref" 2>&1
   echo "exit=$?" >> "$f.ref")
  grep -q '^exit=\(124\|137\)$' "$f.ref" && rm -f "$f.lua" "$f.ref"
  return 0
}
caseref() {    # casefile
  local n; n=$(basename "$1" .lua)
  (cd "$HERE/cases" && ulimit -S -s 1100 && : | env -i PATH="$W/ref:$PATH" LC_ALL=C \
     timeout -k 2 20 lua "$n.lua" > "$W/res/case-$n.ref" 2>&1; echo "exit=$?" >> "$W/res/case-$n.ref")
}
export -f genref caseref; export W STOCK HERE
{ for g in $GENS; do for s in $(seq 1 "$FSEEDS"); do echo "genref $g $s"; done; done
  for c in "$HERE"/cases/[!_]*.lua; do echo "caseref $c"; done; } |
  taskset -c "$CPUS" xargs -P "$J" -L 1 bash -c '"$@"' _
CASES=$(ls "$HERE"/cases/[!_]*.lua)
# asynchook.c against the mutate build, and its reference (interpreter)
timeout 60 gcc -O1 -std=gnu99 -DLUA_USE_LINUX -I"$MB" "$HERE/asynchook.c" "$MB/liblua.a" \
  -lm -ldl -o "$W/asynchook" ||
  { echo "mutate: building asynchook.c against the mutate build failed"; exit 2; }
(env -i LUA_JIT=0 timeout -k 2 20 "$W/asynchook" "$HERE/asynchook.lua" > "$W/res/ah.ref" 2>&1
 echo "exit=$?" >> "$W/res/ah.ref")
TESTES=$(cd "$MB/testes" && timeout 10 ../lua "$HERE/suite.lua")

# ------------------------------------------------------------ one mutant
modeenv() {
  case "$1" in
    def)  echo "LUA_JIT=1" ;;
    thr0) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0" ;;
    exit) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit" ;;
    spec0)  echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_SPEC_THRESHOLD=0" ;;
    specs1) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_SPEC_THRESHOLD=0 LUA_JIT_SPEC_STRESS=1" ;;
    specs7) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_SPEC_THRESHOLD=0 LUA_JIT_SPEC_STRESS=7" ;;
  esac
}
# prog MUT MODE FILE DIR NAME OUT: run FILE (cwd DIR) as 'lua NAME', compare with OUT.ref
prog() {
  local o=$6.$1.$2
  (cd "$4" && ulimit -S -s 1100 && : | env -i PATH="$W/jit:$PATH" LC_ALL=C LUA_JIT_MUTATE="$1" \
     $(modeenv "$2") timeout -k 1 "${TMOP:-5}" lua "$5" > "$o" 2>&1; echo "exit=$?" >> "$o") 2>/dev/null
  if cmp -s "$6.ref" "$o"; then rm -f "$o"; return 1; fi
  return 0
}
fuzzset() {    # MUT NSEEDS MODES -> prints the catching check
  local m g s f
  for m in $3; do for g in $GENS; do for s in $(seq 1 "$2"); do
    f=$W/prog/$g-$s; [ -f "$f.lua" ] || continue
    if prog "$1" "$m" "$f.lua" "$W/prog" "$g-$s.lua" "$f"; then
      echo "fuzz-$g seed $s [$m]"; return 0; fi
  done; done; done
  return 1
}
caseset() {    # MUT MODES
  local m c n
  for m in $2; do for c in $CASES; do
    n=$(basename "$c" .lua)
    if TMOP=20 prog "$1" "$m" "$c" "$HERE/cases" "$n.lua" "$W/res/case-$n"; then
      echo "case $n [$m]"; return 0; fi
  done; done
  return 1
}
ahset() {      # MUT MODES: asynchook.lua must print what the interpreter prints
  local m o
  for m in $2; do
    o=$W/res/ah.$1.$m
    (env -i LUA_JIT_MUTATE="$1" $(modeenv "$m") timeout -k 2 20 "$W/asynchook" \
       "$HERE/asynchook.lua" > "$o" 2>&1; echo "exit=$?" >> "$o")
    if ! cmp -s "$W/res/ah.ref" "$o"; then echo "asynchook [$m]"; return 0; fi
    rm -f "$o"
  done
  return 1
}
testes1() {    # MUT MODE FILE: an upstream file must pass
  if ! (cd "$MB/testes" && ulimit -S -s 1100 && : | env -i PATH="$PATH" HOME="$HOME" LUA_JIT_MUTATE="$1" \
        $(modeenv "$2") timeout -k 3 60 ../lua -e "_port=true" -W "$HERE/suite.lua" -port "$3" \
        > "$W/res/testes-$1-$3.$2" 2>&1); then
    echo "testes $3 [$2]"; return 0; fi
  rm -f "$W/res/testes-$1-$3.$2"; return 1
}
decideset() {  # MUT: a decision mutant (DECIDE) against decide.sh's pins
  echo " $DECIDE " | grep -qF " $1 " || return 1
  LUA_JIT_MUTATE="$1" timeout -k 2 120 "$HERE/decide.sh" --lua "$MB/lua" > /dev/null 2>&1 && return 1
  echo "decide.sh"
}
mut1() {       # MUT -> one result line (quick set, first catch wins)
  local by
  case $1 in
    *hook*|*poll*|*gconly*|*protonly*)  # usually caught by asynchook alone
      by=$(ahset "$1" "thr0 exit def") || by=$(fuzzset "$1" "$QSEEDS" "thr0 spec0") ||
        by=$(caseset "$1" "thr0 exit") || by=$(fuzzset "$1" "$QSEEDS" "specs1") ||
        { echo "SURVIVED $1"; return; } ;;
    *)
      by=$(decideset "$1") ||
        by=$(fuzzset "$1" "$QSEEDS" "thr0 spec0") || by=$(caseset "$1" "thr0 exit") ||
        by=$(fuzzset "$1" "$QSEEDS" "specs1") || by=$(ahset "$1" "thr0 exit def") ||
        { echo "SURVIVED $1"; return; } ;;
  esac
  echo "CAUGHT $1  by $by"
}
fjob() {       # MUT KIND ARG MODE: one chunk of the full set
  local by=
  case $2 in
    fuzz) by=$(GENS=$3 fuzzset "$1" "$FSEEDS" "$4") ;;
    case) by=$(caseset "$1" "$4") ;;
    testes) by=$(testes1 "$1" "$4" "$3") ;;
    ah) by=$(ahset "$1" "$4") ;;
  esac
  [ -n "$by" ] && echo "CAUGHT $1  by $by"
  return 0
}
export -f modeenv prog fuzzset caseset ahset testes1 decideset mut1 fjob
export GENS CASES TESTES MB QSEEDS FSEEDS DECIDE

# the unmutated binary must pass (else every mutant "is caught")
base=$( { for g in $GENS; do echo "fuzz $g thr0"; done; echo "case - thr0"; echo "case - exit"
         for md in thr0 exit def; do echo "ah - $md"; done; } |
  taskset -c "$CPUS" xargs -P "$J" -L 1 bash -c 'fjob "" "$@"' _ | head -3)
if [ -n "$base" ]; then echo "mutate: the UNMUTATED mutate build already fails: $base"; exit 2; fi

# quick set, one job per mutant
if [ $FULLALL = 0 ]; then
  echo "$POINTS" | taskset -c "$CPUS" xargs -P "$J" -I{} bash -c 'mut1 {}' > "$W/results1"
  grep '^CAUGHT' "$W/results1" > "$W/results"
  SURV=$(grep '^SURVIVED' "$W/results1" | awk '{print $2}')
else
  : > "$W/results"; SURV=$POINTS
fi
# full set for the survivors, in parallel chunks (mutant x check)
if [ -n "$SURV" ]; then
  for m in $SURV; do
    for g in $GENS; do for md in thr0 exit def specs1 specs7; do echo "$m fuzz $g $md"; done; done
    echo "$m case - def"; echo "$m case - specs7"
    for f in $TESTES; do echo "$m testes $f thr0"; echo "$m testes $f exit"; done
  done | taskset -c "$CPUS" xargs -P "$J" -L 1 bash -c 'fjob "$@"' _ > "$W/results2"
  for m in $SURV; do
    l=$(grep -m1 "^CAUGHT $m " "$W/results2")
    if [ -n "$l" ]; then echo "$l (full set)"; else echo "SURVIVED $m"; fi
  done >> "$W/results"
fi
knownwhy() { echo "$KNOWN" | awk -v n="$1" '$1 == n { $1 = ""; print substr($0, 2) }'; }
while read -r st n rest; do
  why=$(knownwhy "$n")
  if [ -n "$why" ] && [ "$st" = SURVIVED ]; then st=KNOWN; rest="($why)"
  elif [ -n "$why" ]; then rest="$rest  [listed in KNOWN: remove it]"; fi
  echo "$st $n $rest"
done < "$W/results" > "$W/results.k"; mv "$W/results.k" "$W/results"
sort -k2 "$W/results" | while read -r st n rest; do printf '%-9s %-40s %s\n' "$st" "$n" "$rest"; done
nk=$(grep -c '^KNOWN' "$W/results")
ns=$(grep -c '^SURVIVED' "$W/results")
nc=$(grep -c '^CAUGHT' "$W/results")
[ $KEEP = 1 ] || rm -rf "$W/prog"
printf 'mutate: %d mutants: %d caught, %d known survivors, %d SURVIVED, %.1fs\n' "$NP" "$nc" "$nk" "$ns" \
  "$(echo "($(date +%s%N) - $T0)/10^9" | bc -l)"
[ "$ns" = 0 ]
