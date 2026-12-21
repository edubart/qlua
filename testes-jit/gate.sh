#!/usr/bin/env bash
# testes-jit/gate.sh -- fast JIT gate: build configs x JIT modes x testes files,
# all in parallel, every process under 'timeout'.  See README.md.
#   gate.sh [--full] [--config c1,c2] [--mode m1,m2] [--file f1.lua,f2.lua]
#           [--timeout S] [--src DIR] [-v]
# configs: release ltests (default), asan hardstack (--full); modes: off thr0 exit (force)
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SRC=$(cd "$HERE/.." && pwd)
BUILD="$HERE/.build"
CPUS=${GATE_CPUS:-4-31}
TMO=60
CONFIGS="release ltests"
MODES="off thr0 exit"
FILES=
VERBOSE=0
FULL=0
NOSKIP=   # --file runs the named files even if listed in SKIP_TABLE

# Files that exceed the per-process cap (or fail on the UNTOUCHED upstream
# tree) in a given config; measured on 'git archive HEAD' (Lua 5.5.1).
# Format: config:file reason
SKIP_TABLE="
hardstack:api.lua        >60 s (stack realloc at every check x deep stack-overflow tests)
hardstack:coroutine.lua  >60 s (same)
hardstack:cstack.lua     >60 s (same)
hardstack:errors.lua     >60 s (same)
hardstack:memerr.lua     upstream FAIL: memerr.lua:400 assert (GC-during-getinfo check)
"

while [ $# -gt 0 ]; do
  case "$1" in
    --full) FULL=1 ;;
    --config|-c) CONFIGS=${2//,/ }; shift ;;
    --mode|-m) MODES=${2//,/ }; shift ;;
    --file|-f) FILES=${2//,/ }; NOSKIP=1; shift ;;
    --timeout) TMO=$2; shift ;;
    --src) SRC=$(cd "$2" && pwd); shift ;;
    --builddir) BUILD=$2; shift ;;
    -v) VERBOSE=1 ;;
    -h|--help) sed -n 2,6p "$0"; exit 0 ;;
    *) echo "gate: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
[ "$FULL" = 1 ] && [ "$CONFIGS" = "release ltests" ] && CONFIGS="release ltests asan hardstack"
LT="-DLUA_USER_H='\"ltests.h\"' -Og -g"
SAN="-fsanitize=address,undefined -fno-sanitize-recover=undefined -fno-omit-frame-pointer"
makevars() {   # cfg -> make arguments (one per line); TESTS lands in CFLAGS
  case "$1" in
    release)   ;;
    ltests)    echo "TESTS=$LT" ;;
    hardstack) echo "TESTS=$LT -DHARDSTACKTESTS" ;;
    asan)      echo "TESTS=-O1 -g -DLUAI_ASSERT $SAN"; echo "MYLDFLAGS=-Wl,-E $SAN" ;;
    *) echo "gate: unknown config $1" >&2; return 1 ;;
  esac
  local v="GATE_MAKEVARS_$1"; [ -n "${!v:-}" ] && printf '%s\n' ${!v}
  return 0
}
modeenv() {
  case "$1" in
    off)  echo "LUA_JIT=0" ;;
    thr0) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0" ;;
    exit) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_STRESS=exit" ;;
    force) echo "LUA_JIT=1 LUA_JIT_THRESHOLD=0 LUA_JIT_FORCE=1" ;;
    *) echo "gate: unknown mode $1" >&2; return 1 ;;
  esac
}
for m in $MODES; do modeenv "$m" >/dev/null || exit 2; done
T0=$(date +%s.%N)
mkdir -p "$BUILD/logs"

# ---------------------------------------------------------------- build
build() {      # cfg: snapshot $SRC into $BUILD/$cfg (rebuild only if hash changed)
  local c=$1 d="$BUILD/$1" h mv
  mv=$(makevars "$c") || return 1
  h=$( { cd "$SRC" && ls -1 *.c *.h *.lua makefile testes/*.lua rpmalloc/* 2>/dev/null | sort |
         xargs sha1sum; echo "$mv"; } | sha1sum | cut -c1-16)
  if [ -x "$d/lua" ] && [ "$(cat "$d/.hash" 2>/dev/null)" = "$h" ]; then return 0; fi
  rm -rf "$d"; mkdir -p "$d/testes"
  (cd "$SRC" && cp -p *.c *.h makefile "$d/" && { cp -p *.lua "$d/" 2>/dev/null; true; } &&
   cp -p testes/*.lua "$d/testes/" && { [ ! -d rpmalloc ] || cp -pr rpmalloc "$d/"; })
  local args=(); while IFS= read -r l; do [ -n "$l" ] && args+=("$l"); done <<<"$mv"
  if taskset -c "$CPUS" make -C "$d" -j16 "${args[@]}" >"$BUILD/logs/build-$c.log" 2>&1; then
    echo "$h" > "$d/.hash"
  else echo "gate: BUILD FAILED for $c (see $BUILD/logs/build-$c.log)"; tail -5 "$BUILD/logs/build-$c.log"; return 1
  fi
}
OKCFG=
for c in $CONFIGS; do build "$c" > "$BUILD/logs/.b-$c" 2>&1 & done; wait
for c in $CONFIGS; do
  cat "$BUILD/logs/.b-$c"; [ -s "$BUILD/logs/.b-$c" ] || OKCFG="$OKCFG $c"; rm -f "$BUILD/logs/.b-$c"
done
# stencil verifier (stencilcheck.lua): the generated stencil tables of each
# built config against its stencil objects (~1 s each, in parallel)
SCFAIL=
for c in $OKCFG; do
  ( cd "$BUILD/$c" && objs=$(ls ljit_s_*.base.o 2>/dev/null | sed 's/^/base:/') &&
    { [ -n "$objs" ] || { echo "stencilcheck: no JIT, 0 errors"; exit 0; }
      timeout 60 ./lua "$HERE/stencilcheck.lua" ljit_stencils.h $objs; } \
    > "$BUILD/logs/stencilcheck-$c.log" 2>&1 ) &
done; wait
for c in $OKCFG; do
  if ! grep -q '^stencilcheck: .* 0 errors$' "$BUILD/logs/stencilcheck-$c.log"; then
    echo "gate: STENCILCHECK FAILED for $c (see $BUILD/logs/stencilcheck-$c.log)"
    tail -5 "$BUILD/logs/stencilcheck-$c.log"; SCFAIL="$SCFAIL $c"
  fi
done
TB=$(date +%s.%N)

# ---------------------------------------------------------------- allocator test
# rpalloctest.c (srpmalloc, the allocator of the 'lua' executable): seeds 1
# and 2, plus seed 3 under ASan+UBSan with --full; alongside the testes jobs
ATESTS=; APIDS=
atest() {      # variant seeds sweep-stride cflags...
  local v=$1 seeds=$2 st=$3 s p rc=0 pids=; shift 3
  local b="$BUILD/rpalloctest-$v" log="$BUILD/logs/rpalloctest-$v.log"
  taskset -c "$CPUS" cc -std=gnu99 -Wall -Wno-alloc-size-larger-than -g -I"$SRC" "$@" \
    -o "$b" "$SRC/testes-jit/rpalloctest.c" > "$log" 2>&1 || return 1
  for s in $seeds; do
    taskset -c "$CPUS" timeout 60 "$b" "$s" 3 "$st" > "$log.$s" 2>&1 & pids="$pids $!"
  done
  for p in $pids; do wait "$p" || rc=1; done
  for s in $seeds; do cat "$log.$s"; rm -f "$log.$s"; done >> "$log"
  return $rc
}
if [ -f "$SRC/rpmalloc/srpmalloc.c" ] && [ -f "$SRC/testes-jit/rpalloctest.c" ]; then
  atest plain "1 2" 1 -O2 & APIDS=$!; ATESTS=plain
  if [ "$FULL" = 1 ]; then
    atest san 3 8 -O1 -fno-omit-frame-pointer -fsanitize=address,undefined \
      -fno-sanitize-recover=undefined & APIDS="$APIDS $!"; ATESTS="plain san"
  fi
fi

# ---------------------------------------------------------------- jobs
ALLFILES=$(cd "$BUILD/${OKCFG# }" 2>/dev/null && cd testes && timeout 10 ../lua "$HERE/suite.lua") ||
  ALLFILES=$(cd "$SRC/testes" && timeout 10 lua "$HERE/suite.lua" 2>/dev/null)
[ -n "$FILES" ] || FILES=$ALLFILES
RES="$BUILD/logs/results"; : > "$RES"
TIMES="$BUILD/logs/times"; touch "$TIMES"
JOBS=$(for c in $OKCFG; do for m in $MODES; do for f in $FILES; do
         [ -z "$NOSKIP" ] && echo "$SKIP_TABLE" | grep -q "^$c:$f " && { echo "$c $m $f SKIP 0" >> "$RES"; continue; }
         t=$(awk -v k="$c $m $f" '$1" "$2" "$3==k {print $4}' "$TIMES"); echo "${t:-99} $c $m $f"
       done; done; done | sort -rn | cut -d' ' -f2-)
run1() {       # cfg mode file  (one testes file in its own process)
  local c=$1 m=$2 f=$3 t0 rc st; local log="$BUILD/logs/$c.$m.$f.log"
  local -a extra=(); [ "$c" = asan ] && extra=(ASAN_OPTIONS=detect_leaks=0:abort_on_error=0)
  t0=$(date +%s%N)
  (cd "$BUILD/$c/testes" && ulimit -S -s 1100 && : | env -i PATH="$PATH" HOME="$HOME" \
     $(modeenv "$m") "${extra[@]}" timeout -k 3 "$TMO" ../lua -e "_port=true" -W "$HERE/suite.lua" -port "$f") \
     > "$log" 2>&1
  rc=$?
  case $rc in 0) st=PASS ;; 124|137) st=TIMEOUT ;; *) st="FAIL($rc)" ;; esac
  [ $st = PASS ] && ! grep -q '^final OK' "$log" && st=FAIL
  echo "$c $m $f $st $(( ($(date +%s%N) - t0) / 1000000 ))" >> "$RES"
  [ $st != PASS ] && echo "  $st: $c $m $f  (log: $log)"
  return 0
}
export -f run1 modeenv; export BUILD HERE TMO RES
NCPU=$(taskset -c "$CPUS" nproc)
[ -n "$JOBS" ] && echo "$JOBS" | taskset -c "$CPUS" xargs -P "$NCPU" -L 1 bash -c 'run1 "$@"' _
AFAIL=; i=0; for p in $APIDS; do
  i=$((i+1)); wait "$p" || AFAIL="$AFAIL $(echo $ATESTS | cut -d' ' -f$i)"; done
TE=$(date +%s.%N)

# ---------------------------------------------------------------- report
awk '$4 != "SKIP" {print $1, $2, $3, $5}' "$RES" | sort -u -k1,3 > "$TIMES.new"
{ awk 'NR==FNR {k[$1" "$2" "$3]=1; print; next} !(($1" "$2" "$3) in k)' "$TIMES.new" "$TIMES"; } > "$TIMES.tmp"
mv "$TIMES.tmp" "$TIMES"; rm -f "$TIMES.new"
FAILS=0
printf '\n%-10s' "config"; for m in $MODES; do printf ' %-28s' "$m"; done; echo
for c in $CONFIGS; do
  printf '%-10s' "$c"
  for m in $MODES; do
    if ! echo " $OKCFG " | grep -q " $c "; then printf ' %-28s' "BUILD-FAIL"; FAILS=$((FAILS+1)); continue; fi
    s=$(awk -v c="$c" -v m="$m" '$1==c && $2==m {
          if ($4=="PASS") p++; else if ($4=="SKIP") k++; else f++
          if ($5 > mx) {mx=$5; mf=$3} n+= $5 }
        END { printf "%s %d/%d %4.1fs max %.1fs%s", ((f || !p) ? "FAIL" : "PASS"), p, p+f, n/1000, mx/1000,
              (k ? " skip" k : "") }' "$RES")
    case $s in FAIL*) FAILS=$((FAILS+1)) ;; esac
    printf ' %-28s' "$s"
  done; echo
done
awk '$4 != "PASS" && $4 != "SKIP" {print "  " $4 ": " $1 " " $2 " " $3}' "$RES"
[ "$VERBOSE" = 1 ] && awk '$4 != "PASS" && $4 != "SKIP" {print $1"."$2"."$3".log"}' "$RES" |
  while read -r l; do echo "== $l"; tail -15 "$BUILD/logs/$l"; done
printf 'build %.1fs, tests %.1fs, total %.1fs (sum = cpu-ish seconds of the cell; per-process timeout %ss)\n' \
  "$(echo "$TB - $T0" | bc)" "$(echo "$TE - $TB" | bc)" "$(echo "$TE - $T0" | bc)" "$TMO"
for c in $SCFAIL; do echo "  STENCILCHECK FAIL: $c"; FAILS=$((FAILS+1)); done
[ -n "$ATESTS" ] && echo "rpalloctest ($ATESTS): ${AFAIL:+FAIL:}${AFAIL:-PASS}"
for t in $AFAIL; do echo "  RPALLOCTEST FAIL: $t (log: $BUILD/logs/rpalloctest-$t.log)"; FAILS=$((FAILS+1)); done
[ "$FAILS" = 0 ] && echo "gate: ALL PASS" || echo "gate: $FAILS cell(s) FAILED"
[ "$FAILS" = 0 ]
