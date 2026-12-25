#!/usr/bin/env bash
# testes-jit/mutate.sh -- mutation testing of the JIT's guards (README.md).
#   mutate.sh [--only n1,n2|--match REGEX|--since COMMIT] [-j N] [--full] [--keep] [--save]
# Builds the 'mutate' config (release + -DLUAJ_MUTATE, gate.sh), lists its
# mutation points (LUA_JIT_MUTATE=list) and runs the checks once per point
# with that mutant active.  A mutant is CAUGHT when some check differs from
# stock Lua 5.5.1 (output or exit status, crash or timeout); a mutant no
# check catches SURVIVED: a guard no test needs, i.e. a hole in the tests.
# Checks, stopping at the first catch:
#   last:  the check that caught this mutant before, from mutate.last (--save
#          adds the catches it does not have yet; a point may have several);
#          a mutant it misses goes through all the others
#   quick: asynchook.lua (asynchook.c linked against the mutate build;
#          hooks set the way a signal handler does) in thr0, exit and def
#          against its LUA_JIT=0 output -- first for the hook points
#          (names with hook/poll/gconly/protonly), last for the others --;
#          fuzz programs (GENS below, few seeds) in mode thr0,
#          then every Lua test (cases/ and suite/) in thr0, exit and virt
#          (decision mutants, DECIDE below: decide.sh before all of these)
#   full (survivors of quick, or every mutant with --full), in parallel
#          chunks: more fuzz
#          seeds in thr0/exit/def, every case in def, and the
#          upstream testes files in thr0 and exit (pass/fail)
# One line per mutant ("CAUGHT name  by <check>" / "SURVIVED name"),
# a summary, exit status 1 if any mutant survived.  Mutants run in
# parallel (-j, default: CPUs of GATE_CPUS).  Work in .build/mutate-run/.
# --since COMMIT, for development: only the points whose source file differs
# from COMMIT (and points that no source file names).
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SRC=$(cd "$HERE/.." && pwd)
. "$HERE/pool.sh"
J=$NCPU
ONLY=; MATCH=; SINCE=; FULLALL=0; KEEP=0; SAVE=0
LAST=$HERE/mutate.last      # "POINT CHECK" lines
QSEEDS=${MUT_QSEEDS:-40}     # quick: seeds per generator
FSEEDS=${MUT_FSEEDS:-400}    # full: seeds per generator
while [ $# -gt 0 ]; do
  case "$1" in
    --only) ONLY=${2//,/ }; shift ;;
    --match) MATCH=$2; shift ;;
    -j) J=$2; shift ;;
    --full) FULLALL=1 ;;
    --keep) KEEP=1 ;;
    --since) SINCE=$(git -C "$SRC" rev-parse --verify "$2^{commit}") || exit 2; shift ;;
    --save) SAVE=1 ;;
    -h|--help) sed -n 2,27p "$0"; exit 0 ;;
    *) echo "mutate: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
# Pre-existing guards whose mutant no test catches yet, each with the
# reason; they still run and are reported as KNOWN (not a failure).
# Remove an entry once a test
# catches it (mutate.sh then says so).
KNOWN="
t2.fact.loop the code after a loop is also reached by the edge that skips it, which has no items
t2.method.slot only the self-check sees it (case t2_mm_chain with -DLUAJ_T2CHECK)
t2.upv.store only the self-check sees it (cases tr_upval_join, tr_setupval_spill with -DLUAJ_T2CHECK)
t2.op.size only keeps a read inside the hash part: the check of the key behind it fails as well
t2.items.step a loop whose step is not 1 is not taken before the check (shortloop)
t2.virt.keptcopy kept values live above the frame now, not among a virtual table's fields
t1.append.sthere no template comes to the insertion with a name that has a value
t2.lib.first only recover.sh sees it, with a hardware counter of instructions, which the cloud lacks
t2.lib.newer the same
t1.lib.str.memory needs a refused allocation, which only the ltests build has (case t2_lib_nomem)
t2.type.use no code of Lua's compiler reads the result again
t2.virt.again the counts of fields differ then, and the analysis gives the table up
t2.virt.merge a table made on the edge does the same, one pass of the analysis later
"
# Decision mutants: points whose mutant changes what the JIT decides, not
# how a program behaves; caught when decide.sh's pinned decisions change, or a
# loop does not come back to its regions (recover.sh).
DECIDE="t1.lib.setmt.mode t2.inl.loops t2.inl.inner t2.concat.leave t2.room.more t2.lib.newer t2.lib.first t2.lib.node2 t2.lib.fuse t2.ver.entry t2.ver.cap t2.ver.first t2.ver.num t2.ver.any t2.room.head t2.peek.type t2.fb.nohoist t2.meet.type t2.edge.fact t2.work t2.cold.runs t2.field.leave t2.key.leave t2.set.leave t2.node.moved t2.upv.learn"
T0=$(date +%s%N)
case ${CC:-gcc} in   # (as in check.sh, which exports it and builds the second)
  gcc) STOCK=${STOCK:-$SRC/bench/.build/lua-stock} ;;
  *) STOCK=${STOCK:-$HERE/.build/stock-${CC##*/}/lua} ;;
esac
[ -x "$STOCK" ] || { echo "mutate: no stock binary $STOCK (bench/build-engines.sh)"; exit 2; }
# ------------------------------------------------------------ build
"$HERE/gate.sh" --config mutate --mode thr0 --file math.lua > /dev/null 2>&1 ||
  { echo "mutate: building/smoke-testing the mutate config failed (testes-jit/gate.sh --config mutate --mode thr0 --file math.lua)"; exit 2; }
MB=$HERE/.build/mutate
W=$HERE/.build/mutate-run; rm -rf "$W"; mkdir -p "$W/ref" "$W/jit" "$W/prog" "$W/res"
ln -s "$STOCK" "$W/ref/lua"; ln -s "$MB/lua" "$W/jit/lua"
POINTS=$(LUA_JIT_MUTATE=list timeout 10 "$MB/lua" | awk '{print $1}' | sort -u)
ALLPOINTS=$POINTS
if [ -n "$ONLY" ]; then
  for n in $ONLY; do echo "$POINTS" | grep -qx "$n" || { echo "mutate: no point '$n'"; exit 2; }; done
  POINTS=$(printf '%s\n' $ONLY)
fi
if [ -n "$SINCE" ]; then
  names() {  # FILE...: the points they name, whole or by a pasted prefix ("t1.im." name ".id")
    local p src; src=$(cd "$SRC" && cat /dev/null "$@" 2>/dev/null)
    for p in $ALLPOINTS; do case $src in *"\"$p\""*|*"\"${p%.*.*}.\""*) echo "$p" ;; esac; done
  }
  new=$(cd "$SRC" && git ls-files -o --exclude-standard -- '*.c' '*.h')
  changed="$new $(cd "$SRC" && git diff --name-only "$SINCE" -- '*.c' '*.h')"
  POINTS=$(comm -12 <(echo "$POINTS") <({ names $changed
    comm -23 <(echo "$POINTS") <(names $new $(cd "$SRC" && git ls-files -- '*.c' '*.h')); } | sort -u))
  [ -n "$POINTS" ] || { echo "mutate: no mutation point in the files changed since $SINCE"; exit 0; }
fi
[ -n "$MATCH" ] && POINTS=$(echo "$POINTS" | grep -E "$MATCH")
NP=$(echo "$POINTS" | grep -c .)
[ "$NP" -gt 0 ] || { echo "mutate: no mutation points"; exit 2; }

# ------------------------------------------------------------ references
# fuzz programs (generated and run once by stock) and case outputs
GENS="virt spec table call t2 mm obj general str"
genref() {     # gen seed
  local g=$1 s=$2 f gf=fuzzgen_$1.lua; [ "$1" = general ] && gf=fuzzgen.lua
  f=$W/prog/$g-$s; [ ! -f "$f.ref" ] || return 0
  timeout 5 "$STOCK" "$HERE/$gf" "$s" 40 > "$f.lua" 2>/dev/null || { rm -f "$f.lua"; return; }
  (cd "$W/prog" && ulimit -S -s 1100 && ulimit -S -t 5 && : | env -i PATH="$W/ref:$PATH" LC_ALL=C timeout -k 1 50 lua "$g-$s.lua" > "$f.ref" 2>&1
   echo "exit=$?" >> "$f.ref") 2>/dev/null
  grep -q '^exit=\(124\|137\|152\)$' "$f.ref" && rm -f "$f.lua" "$f.ref"
  return 0
}
casename() {   # casefile -> its name in mutate.last: without cases/ and .lua
  local n=${1#"$HERE"/}; n=${n#cases/}; echo "${n%.lua}"
}
caseref() {    # casefile
  local n o; n=$(casename "$1"); o=$W/res/case-${n//\//.}.ref; [ -f "$1" ] && [ ! -f "$o" ] || return 0
  (cd "$(dirname "$1")" && ulimit -S -s 1100 && ulimit -S -t 20 && : | env -i PATH="$W/ref:$PATH" LC_ALL=C \
     timeout -k 2 200 lua "$(basename "$1")" > "$o" 2>&1; echo "exit=$?" >> "$o") 2>/dev/null
}
export -f genref casename caseref; export W STOCK HERE
refs() {       # LASTSEED: every case, and seeds 1 to LASTSEED of every generator
  { for g in $GENS; do for s in $(seq 1 "$1"); do echo "genref $g $s"; done; done
    for c in $CASES; do echo "caseref $c"; done; } | runjobs
}
CASES=$(alltests)
# asynchook.c against the mutate build, and its reference (interpreter)
timeout 60 ${CC:-gcc} -O1 -std=gnu99 -DLUA_USE_LINUX -I"$MB" "$HERE/asynchook.c" "$MB/liblua.a" \
  -lm -ldl -o "$W/asynchook" ||
  { echo "mutate: building asynchook.c against the mutate build failed"; exit 2; }
(env -i LUA_JIT=0 timeout -k 2 20 "$W/asynchook" "$HERE/asynchook.lua" > "$W/res/ah.ref" 2>&1
 echo "exit=$?" >> "$W/res/ah.ref")
TESTES=$(cd "$MB/testes" && timeout 10 ../lua "$HERE/suite.lua")

# ------------------------------------------------------------ one mutant
modeenv() {
  case "$1" in
    def)  echo "LUA_JIT=1 LUA_JIT_THRESHOLD=64" ;;
    thr0) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0" ;;
    exit) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit" ;;
    virt) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_VIRTUAL=1" ;;
  esac
}
# (limits are of CPU time, so that a busy machine fails nothing)
# prog MUT MODE FILE DIR NAME OUT: run FILE (cwd DIR) as 'lua NAME', compare with
# OUT.ref; the job's last output, of the catch if any, stays in res/out.MUT.PID
prog() {
  local o=$W/res/out.$1.$$
  (cd "$4" && ulimit -S -s 1100 && ulimit -S -t "${TMOP:-5}" && : | env -i PATH="$W/jit:$PATH" LC_ALL=C LUA_JIT_MUTATE="$1" \
     $(modeenv "$2") timeout -k 1 "${TMOP:-5}0" lua "$5" > "$o" 2>&1; echo "exit=$?" >> "$o") 2>/dev/null
  ! cmp -s "$6.ref" "$o"
}
fuzzset() {    # MUT SEEDS MODES -> prints the catching check
  local m g s f
  for m in $3; do for g in $GENS; do for s in $2; do
    f=$W/prog/$g-$s; [ -f "$f.lua" ] || continue
    if prog "$1" "$m" "$f.lua" "$W/prog" "$g-$s.lua" "$f"; then
      echo "fuzz-$g seed $s [$m]"; return 0; fi
  done; done; done
  return 1
}
caseset() {    # MUT MODES
  local m c n
  for m in $2; do for c in $CASES; do
    n=$(casename "$c")
    if TMOP=20 prog "$1" "$m" "$c" "$(dirname "$c")" "$(basename "$c")" "$W/res/case-${n//\//.}"; then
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
decideset() {  # MUT: a decision mutant (DECIDE), or none, against the pins of decide.sh
               # and what recover.sh expects
  [ -z "$1" ] || [[ " $DECIDE " = *" $1 "* ]] || return 1
  if ! LUA_JIT_MUTATE="$1" timeout -k 2 120 "$HERE/decide.sh" --lua "$MB/lua" > /dev/null 2>&1; then
    echo "decide [thr0]"
  elif ! LUA_JIT_MUTATE="$1" timeout -k 2 120 "$HERE/recover.sh" --lua "$MB/lua" > /dev/null 2>&1; then
    echo "decide [recover]"
  else return 1; fi
}
last1() {      # MUT CHECK...: one check, as printed by the functions above
  local k=$2 a=${3:-} b=${*: -1}; b=${b//[][]/}
  case $k in
    fuzz-*) GENS=${k#fuzz-} fuzzset "$1" "$4" "$b" ;;
    case) [[ $a = */* ]] || a=cases/$a
          [ -f "$HERE/$a.lua" ] && CASES=$HERE/$a.lua caseset "$1" "$b" ;;
    testes) [ -f "$MB/testes/$a" ] && testes1 "$1" "$b" "$a" ;;
    asynchook) ahset "$1" "$b" ;;
    decide) decideset "$1" ;;
    *) return 1 ;;
  esac
}
mutlast() {    # MUT CHECK...: the remembered check -> a result line if it catches MUT
  local by; by=$(last1 "$@") && echo "CAUGHT $1  by $by (last)"
}
mut1() {       # MUT -> one result line (quick set, first catch wins)
  local by
  case $1 in
    *hook*|*poll*|*gconly*|*protonly*)  # usually caught by asynchook alone
      by=$(ahset "$1" "thr0 exit def") || by=$(fuzzset "$1" "$QS" thr0) ||
        by=$(caseset "$1" "thr0 exit virt") ||
        { echo "SURVIVED $1"; return; } ;;
    *)
      by=$(decideset "$1") ||
        by=$(fuzzset "$1" "$QS" thr0) || by=$(caseset "$1" "thr0 exit virt") ||
        by=$(ahset "$1" "thr0 exit def") ||
        { echo "SURVIVED $1"; return; } ;;
  esac
  echo "CAUGHT $1  by $by"
}
fjob() {       # MUT KIND ARG MODE [SEED ...]: one chunk of the full set
  local by= s=${*:5}
  case $2 in
    fuzz) by=$(GENS=$3 fuzzset "$1" "${s:-$FS}" "$4") ;;
    case) by=$(caseset "$1" "$4") ;;
    testes) by=$(testes1 "$1" "$4" "$3") ;;
    ah) by=$(ahset "$1" "$4") ;;
  esac
  [ -n "$by" ] && echo "CAUGHT $1  by $by"
  return 0
}
basejob() {    # KIND ...: the same without a mutant
  local by
  if [ "$1" = last ]; then shift; by=$(last1 "" "$@") && echo "$by"
  else fjob "" "$@"; fi
  return 0
}
export -f modeenv prog fuzzset caseset ahset testes1 decideset last1 mutlast mut1 fjob basejob
export GENS CASES TESTES MB DECIDE
QS=$(echo $(seq 1 "$QSEEDS")) FS=$(echo $(seq 1 "$FSEEDS")); export QS FS

# the unmutated binary must pass every check used (else every mutant "is caught")
mustpass() {   # jobs on stdin (the end of a pipe: a subshell, hence '|| exit 2')
  local base; base=$(runjobs)
  [ -z "$base" ] || { echo "mutate: the UNMUTATED mutate build already fails:"; echo "$base" | head -3; return 1; }
}
survivors() { comm -23 <(echo "$POINTS" | sort) <(awk '{ print $2 }' "$W/results" | sort); }
: > "$W/results"; SURV=$POINTS

# the remembered checks
if [ $FULLALL = 0 ] && [ -f "$LAST" ]; then
  awk 'NR == FNR { ok[$1]; next } $1 in ok' <(echo "$POINTS") "$LAST" > "$W/last"
  awk -v d="$HERE" '$2 ~ /^fuzz-/ { print "genref", substr($2, 6), $4 }
                          $2 == "case" { print "caseref", d ($3 ~ /\// ? "/" : "/cases/") $3 ".lua" }' "$W/last" | sort -u | runjobs
  cut -d' ' -f2- "$W/last" | sort -u | sed 's/^/basejob last /' | mustpass || exit 2
  sed 's/^/mutlast /' "$W/last" | runjobs mutlast | sort -u -k2,2 > "$W/results"
  SURV=$(survivors)
fi
# quick set for the others, one job per mutant
if [ -n "$SURV" ]; then
  refs "$QSEEDS"
  { for g in $GENS; do echo "basejob fuzz $g thr0 $QS"; done
    for c in $CASES; do for md in thr0 exit virt; do echo "basejob last case $(casename "$c") [$md]"; done; done
    for md in thr0 exit def; do echo "basejob ah - $md"; done; echo "basejob last decide [thr0]"; } | mustpass || exit 2
  if [ $FULLALL = 0 ]; then
    echo "$SURV" | sed 's/^/mut1 /' | runjobs mutate | grep '^CAUGHT' >> "$W/results"
    SURV=$(survivors)
  fi
fi
# full set for the survivors, in parallel chunks (mutant x check)
if [ -n "$SURV" ]; then
  refs "$FSEEDS"
  for g in $GENS; do echo "basejob fuzz $g thr0"; done | mustpass || exit 2
  for m in $SURV; do
    for g in $GENS; do for md in thr0 exit def; do echo "fjob $m fuzz $g $md"; done; done
    echo "fjob $m case - def"
    for f in $TESTES; do echo "fjob $m testes $f thr0"; echo "fjob $m testes $f exit"; done
  done | runjobs > "$W/results2"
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
if [ $SAVE = 1 ]; then  # add the new catches, drop points that are gone
  { cat "$LAST"; grep -v '(last)' "$W/results" | sed -n 's/^CAUGHT \([^ ]*\)  *by \([^]]*\]\).*/\1 \2/p'; } |
    awk 'NR == FNR { ok[$1]; next } $1 in ok' <(echo "$ALLPOINTS") - | sort -u > "$W/last" && cp "$W/last" "$LAST"
fi
[ $KEEP = 1 ] || rm -rf "$W/prog"
printf 'mutate: %d mutants: %d caught (%d by the check of last time), %d known survivors, %d SURVIVED, %.1fs\n' \
  "$NP" "$nc" "$(grep -c '(last)' "$W/results")" "$nk" "$ns" \
  "$(echo "($(date +%s%N) - $T0)/10^9" | bc -l)"
[ "$ns" = 0 ]
