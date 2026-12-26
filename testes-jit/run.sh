#!/usr/bin/env bash
# testes-jit/run.sh -- the Lua tests: every file of cases/ and suite/*/ runs in
# stock Lua 5.5 and in this Lua, with the JIT off, with tier 1 only and with both
# tiers at once; standard output, errors and exit status must be the same bytes.
#   run.sh [--mode off,tier1,thr0] [--lua BIN] [--stock BIN | --self] [--out DIR]
#          [FILE | DIRECTORY | NAME ...]
# modes: off, tier1, thr0, dflt (nothing set), def (threshold 64), exit (thr0 with an exit
# after every instruction), rN (thr0 with N tier-2 registers), fN (checks of regions
# that fail on purpose, by the seed N), force (fN with a new N); see README.md.
# --strip: the files run without debug information (strip.lua), in both; without
# those with a line "-- needs names".
# --self: the reference is BIN with LUA_JIT=0, for builds with other limits than
# stock (ltests, asan).  A new test is a .lua file in one of these folders;
# names that start with '_' are not tests.  A test that dies of a signal, an
# assertion or a sanitizer fails, unless it has a line "-- may crash"; --self
# leaves out those with a line "-- release only".
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LUA=$HERE/.build/release/lua
STOCK=$HERE/../bench/.build/lua-stock
MODES="off tier1 thr0"
TMO=${DIFF_TIMEOUT:-30}   # seconds of CPU time, for hangs (and ten times as long in all)
. "$HERE/pool.sh"
OUT=$HERE/.build/run
SELF=0; STRIP=; FILES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --lua) LUA=$(realpath "$2"); shift ;;
    --stock) STOCK=$(realpath "$2"); shift ;;
    --self) SELF=1 ;;
    --strip) STRIP=$HERE/strip.lua ;;
    --mode|-m) MODES=${2//,/ }; shift ;;
    --out) OUT=$(realpath -m "$2"); shift ;;
    -*) sed -n 2,19p "$0"; exit 2 ;;
    *) if [ -d "$1" ]; then f=$(find "$(realpath "$1")" -name '_*' -prune -o -name '*.lua' -print | sort)
       elif [ -f "$1" ]; then f=$(realpath "$1")
       else f=$(ls "$HERE"/{cases,suite/*}/"${1%.lua}.lua" 2>/dev/null); fi
       [ -n "$f" ] || { echo "run: no test $1"; exit 2; }
       FILES+=($f) ;;
  esac
  shift
done
[ ${#FILES[@]} = 0 ] && FILES=($(alltests))
[ ${#FILES[@]} -gt 0 ] || { echo "run: FAILED, no tests in $HERE"; exit 2; }
[ -x "$LUA" ] || { echo "run: no binary $LUA (testes-jit/gate.sh --build, or --lua BIN)"; exit 2; }
if [ $SELF = 1 ]; then
  STOCK=$LUA; MODES=" $MODES "; MODES=${MODES/ off / }
  FILES=($(grep -L '^-- release only' "${FILES[@]}"))
  [ ${#FILES[@]} -gt 0 ] || { echo "run: FAILED, no test for --self"; exit 2; }
elif [ ! -x "$STOCK" ]; then echo "run: no stock binary $STOCK (bench/build-engines.sh)"; exit 2; fi
[ -z "$STRIP" ] || FILES=($(grep -L '^-- needs names' "${FILES[@]}"))
for b in "$LUA" "$STOCK"; do  # (else the next 'lua' in PATH would run)
  r=$(ASAN_OPTIONS=detect_leaks=0 "$b" -e 'print(1)' 2>&1 < /dev/null); [ "${r%$'\r'}" = 1 ] || { echo "run: FAILED, $b does not run: $r"; exit 2; }
done
rm -rf "$OUT"; mkdir -p "$OUT/ref" "$OUT/jit"
# both binaries run as plain 'lua' (argv[0] appears in error messages)
ln -s "$(realpath "$STOCK")" "$OUT/ref/lua"; ln -s "$(realpath "$LUA")" "$OUT/jit/lua"
modeenv() {
  case "$1" in
    ref) [ "$SELF" = 0 ] || echo "LUA_JIT=0" ;;
    off) echo "LUA_JIT=0" ;;
    dflt) echo "LUA_JIT=1" ;;
    def) echo "LUA_JIT_THRESHOLD=64" ;;
    thr0) echo "LUA_JIT_THRESHOLD=0" ;;
    tier1) echo "LUA_JIT_THRESHOLD=0 LUA_JIT_TIER=1" ;;
    exit) echo "LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit" ;;
    virt) echo "LUA_JIT_THRESHOLD=0 LUA_JIT_VIRTUAL=1 LUA_JIT_VCHECK=0" ;;
    r[0-9]*) echo "LUA_JIT_THRESHOLD=0 LUA_JIT_T2REGS=${1#r}" ;;
    f[0-9]*) echo "LUA_JIT_THRESHOLD=0 LUA_JIT_FORCE=${1#f}" ;;
    nf[0-9]*) echo "LUA_JIT_THRESHOLD=0 LUA_JIT_FORCE=${1#nf}-" ;;  # (no hooks)
    all-*) echo "$(modeenv "${1#all-}") LUA_JIT_VAL=2" ;;  # (the value compiler takes all loops)
    new-*) echo "$(modeenv "${1#new-}") LUA_JIT_VAL=3" ;;  # (nothing else does)
    *) echo "run: unknown mode $1" >&2; return 1 ;;
  esac
}
MODES=$(forceseeds $MODES)
[[ "$MODES" != *f[0-9]* ]] || TMO=${DIFF_TIMEOUT:-100}  # (more versions to compile)
for m in $MODES; do modeenv "$m" > /dev/null || exit 2; done
outname() { local n=${1#"$HERE"/}; n=${n#cases/}; n=${n%.lua}; echo "${n//\//.}"; }
run1() {       # MODE FILE -> $OUT/<name>.<mode>
  local dir=$OUT/jit o e=$1; o=$OUT/$(outname "$2").$1
  [[ $1 != f* ]] || ! grep -q '^-- no hooks' "$2" || e=n$1
  [ "$1" = ref ] && dir=$OUT/ref
  { cd "$(dirname "$2")" && ulimit -S -s 1100 && ulimit -S -t "$TMO" && : | env -i PATH="$dir:$PATH" LC_ALL=C \
     ASAN_OPTIONS=detect_leaks=0:allocator_may_return_null=1 $(modeenv "$e") \
     timeout -k 2 $((10 * TMO)) lua $STRIP "$(basename "$2")" > "$o" 2>&1
    printf '\nexit=%d\n' $? >> "$o"; } 2> /dev/null
  [ "$SELF" = 0 ] || sed -i 's/^==[0-9]*==/==PID==/' "$o"   # (asan reports)
}
export -f run1 modeenv outname; export TMO OUT SELF HERE STRIP
T0=$(date +%s%N)
for f in "${FILES[@]}"; do for m in ref $MODES; do echo "run1 $m $f"; done; done | runjobs "${OUT##*/}"
fail=0; args="--lua $LUA "; [ $SELF = 0 ] || args+="--self "
[ "$LUA" != "$HERE/.build/release/lua" ] || args=
[ -z "$STRIP" ] || args+="--strip "
failed() {     # KIND MODE FILE
  fail=$((fail + 1)); echo "$1: ${3#"$HERE"/} [$2]"
  [ "$1" != DIFF ] || diff -a "$o.ref" "$o.$2" | head -8 | cut -c1-200 | sed 's/^/    /'
  [ "$1" != CRASH ] || grep -aE 'Sanitizer|runtime error|ssertion' "$o.$2" | head -3 | sed 's/^/    /'
  echo "    rerun: testes-jit/run.sh $args--mode ${2/ref/off} ${3#"$PWD"/}   (outputs: ${o#"$PWD"/}.{ref,$2})"
}
for f in "${FILES[@]}"; do
  o=$OUT/$(outname "$f"); crash=0
  grep -q '^-- may crash' "$f" && crash=1
  # (stock's own assertion about such a case: this build has no reference)
  [ $crash = 1 ] && grep -q 'Assertion' "$o.ref" && continue
  for m in ref $MODES; do
    if grep -qx 'exit=\(124\|137\|152\)' "$o.$m"; then failed TIMEOUT $m "$f"
    elif [ $crash = 0 ] && grep -qaE '^exit=(12[6-9]|1[3-9][0-9]|2[0-9][0-9])$|ERROR: [A-Za-z]*Sanitizer|: runtime error: ' "$o.$m"
    then failed CRASH $m "$f"
    elif ! cmp -s "$o.ref" "$o.$m"; then failed DIFF $m "$f"; fi
  done
done
printf 'run: %d files x (%s; %s): %s, %.1fs (%s alone %.1fs)\n' ${#FILES[@]} \
  "$([ $SELF = 1 ] && echo LUA_JIT=0 || echo stock)" "$(echo $MODES)" "$([ $fail = 0 ] && echo OK || echo "$fail FAILED")" \
  "$(( ($(date +%s%N) - T0) / 1000000 ))e-3" "$([ $SELF = 1 ] && echo reference || echo stock)" \
  "$(printf 'run1 ref %s\n' "${FILES[@]}" | awk 'NR == FNR { w[$0]; next } { t = $1; sub(/^[0-9]+ /, ""); if ($0 in w) s += t }
       END { print s / 1000 }' - "$HERE/.build/times-${OUT##*/}")"
[ $fail = 0 ]
