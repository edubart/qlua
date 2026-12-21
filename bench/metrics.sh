#!/usr/bin/env bash
# bench/metrics.sh [--cpu C] [--out FILE] -- resource metrics of the three
# engines (README.md, "Metrics"): stock (bench/.build/lua-stock),
# qlua-interp (./lua with LUA_JIT=0) and qlua-jit (./lua), over the core,
# ext and validation suites (validation is run, never read).
#   - peak resident memory per program (bench/lib/runperf.c: getrusage)
#     and its geomean ratio to stock
#   - qlua-jit, from one more run under LUA_JIT_STATS=1 (stats-only
#     counters and timers in ljit.c): Protos and tier-2 regions compiled,
#     tier-1 and tier-2 machine-code bytes, JIT data bytes, time spent
#     compiling (absolute and as a share of the program's wall time without
#     stats), code bytes per bytecode instruction compiled
#   - 'size' of ./lua (text, data, bss), of a 'make JIT=0' build of the
#     same tree (built in bench/.build/jit0) and of ljit.o (the stencil
#     tables and the driver)
#   - start-up time of 'lua -e ""' (min of 20) for the three engines
# Prints a Markdown report (also to FILE with --out).  Runs one program at
# a time, pinned to CPU C (default 8: a P-core).
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SRC=$(cd "$HERE/.." && pwd)
CPU=8; OUT=
while [ $# -gt 0 ]; do
  case "$1" in
    --cpu) CPU=$2; shift ;;
    --out) OUT=$2; shift ;;
    -h|--help) sed -n 2,19p "$0"; exit 0 ;;
    *) echo "metrics: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
. "$HERE/lib/cpulock.sh"; cpulock bench
STOCK=$SRC/bench/.build/lua-stock
LUA=$SRC/lua
B=$HERE/.build; RP=$B/runperf; T=$B/metrics; rm -rf "$T"; mkdir -p "$T"
[ -x "$STOCK" ] || { echo "metrics: no $STOCK (bench/build-engines.sh)" >&2; exit 2; }
[ -x "$LUA" ] || { echo "metrics: no $LUA (make)" >&2; exit 2; }
[ -x "$RP" ] || timeout 60 cc -O2 -o "$RP" "$HERE/lib/runperf.c" || exit 2

# run ENGINE DIR FILE TAG: one run under runperf (wall_us ... maxrss_kib)
run() {
  local e=$1 d=$2 f=$3 tag=$4 cmd
  case $e in
    stock) cmd=(env -i "$STOCK") ;;
    interp) cmd=(env -i LUA_JIT=0 "$LUA") ;;
    jit) cmd=(env -i "$LUA") ;;
    jitstats) cmd=(env -i LUA_JIT_STATS=1 "$LUA") ;;
  esac
  (cd "$d" && taskset -c "$CPU" timeout 300 "$RP" "$T/$tag.rp" "${cmd[@]}" "$f" \
     > /dev/null 2> "$T/$tag.err") || echo "metrics: $e $d/$f failed" >&2
}

for suite in core ext validation; do
  case $suite in core) d=$HERE ;; ext) d=$HERE/held ;; validation) d=$HERE/validation ;; esac
  [ -d "$d" ] || continue
  for f in "$d"/*.lua; do
    n=$(basename "$f" .lua)
    for e in stock interp jit jitstats; do run $e "$d" "$n.lua" "$suite-$n-$e"; done
  done
done
for e in stock interp jit; do
  for i in $(seq 20); do
    case $e in
      stock) taskset -c "$CPU" timeout 10 "$RP" "$T/su.rp" env -i "$STOCK" -e "" ;;
      interp) taskset -c "$CPU" timeout 10 "$RP" "$T/su.rp" env -i LUA_JIT=0 "$LUA" -e "" ;;
      jit) taskset -c "$CPU" timeout 10 "$RP" "$T/su.rp" env -i "$LUA" -e "" ;;
    esac
    cat "$T/su.rp" >> "$T/startup-$e"
  done
done
# the 'env -i' exec is in every start-up sample: measure it alone too
for i in $(seq 20); do taskset -c "$CPU" timeout 10 "$RP" "$T/su.rp" env -i true; cat "$T/su.rp" >> "$T/startup-env"; done

# sizes: this build, a JIT=0 build of the same sources, ljit.o
J0=$B/jit0; rm -rf "$J0"; mkdir -p "$J0"
(cd "$SRC" && git ls-files -z | xargs -0 cp --parents -t "$J0" 2>/dev/null; cp ljit*.c ljit*.h "$J0"/)
(cd "$J0" && timeout 300 make -s JIT=0 > "$T/jit0.log" 2>&1) || echo "metrics: JIT=0 build failed" >&2
size "$LUA" "$J0/lua" "$SRC/ljit.o" "$STOCK" > "$T/size" 2>/dev/null
python3 -I - "$T" "$SRC" <<'PY' | tee ${OUT:+"$OUT"}
import sys, os, glob, math, re
T, SRC = sys.argv[1], sys.argv[2]
def rp(tag):
  try: w = open("%s/%s.rp" % (T, tag)).read().split()
  except OSError: return None
  return {"wall": int(w[0]), "rss": int(w[3])}
def gm(xs):
  xs = [x for x in xs if x > 0]
  return math.exp(sum(map(math.log, xs)) / len(xs)) if xs else float("nan")
print("# Metrics\n")
print("Peak RSS in MiB (getrusage, one run each); ratios to stock. qlua-jit")
print("figures from a separate LUA_JIT_STATS=1 run (counts and timers are")
print("stats-only); 'compile %' is compile time over the wall time of the")
print("plain qlua-jit run. Code: tier-1 bytes (without the stats count items)")
print("+ tier-2 bytes; data: constant pools, inline caches (+ stats counters).\n")
allr = {"interp": [], "jit": []}
for suite in ("core", "ext", "validation"):
  progs = sorted({os.path.basename(f)[len(suite) + 1:-len("-stock.rp")]
                  for f in glob.glob("%s/%s-*-stock.rp" % (T, suite))})
  if not progs: continue
  print("## %s\n" % suite)
  print("| program | stock MiB | interp MiB | jit MiB | interp/stock | jit/stock | protos | regions | t1 code B | t2 code B | data B | B/instr | compile ms | compile % |")
  print("|:--|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|")
  rs = {"interp": [], "jit": []}
  for p in progs:
    s, i, j = (rp("%s-%s-%s" % (suite, p, e)) for e in ("stock", "interp", "jit"))
    if not (s and i and j): continue
    err = open("%s/%s-%s-jitstats.err" % (T, suite, p)).read()
    m = re.search(r"protos compiled (\d+).*code (\d+) bytes, data (\d+) bytes", err)
    c = re.search(r"tier1 (\d+) instructions, (\d+) code bytes \(\+\d+ of count items\), ([\d.]+) ms; tier2 (\d+) code bytes, ([\d.]+) ms", err)
    r2 = re.search(r"tier2: candidates \d+, compiled (\d+)", err)
    protos = int(m.group(1)) if m else 0; data = int(m.group(3)) if m else 0
    ni, c1, t1, c2, t2 = (int(c.group(1)), int(c.group(2)), float(c.group(3)),
                          int(c.group(4)), float(c.group(5))) if c else (0, 0, 0.0, 0, 0.0)
    regions = int(r2.group(1)) if r2 else 0
    ri, rj = i["rss"] / s["rss"], j["rss"] / s["rss"]
    rs["interp"].append(ri); rs["jit"].append(rj)
    ms = t1 + t2
    print("| %s | %.1f | %.1f | %.1f | %.3f | %.3f | %d | %d | %d | %d | %d | %.1f | %.2f | %.2f%% |" % (
      p, s["rss"] / 1024, i["rss"] / 1024, j["rss"] / 1024, ri, rj, protos, regions,
      c1, c2, data, c1 / ni if ni else 0, ms, 100 * ms * 1e3 / j["wall"]))
  print("| **geomean** | | | | **%.3f** | **%.3f** | | | | | | | | |\n" % (gm(rs["interp"]), gm(rs["jit"])))
  for k in rs: allr[k] += rs[k]
print("Peak RSS geomean over all programs: qlua-interp/stock %.3f, qlua-jit/stock %.3f\n" % (gm(allr["interp"]), gm(allr["jit"])))
print("## Binary size (`size`, bytes)\n")
print("| file | text | data | bss |\n|:--|--:|--:|--:|")
names = {0: "lua (JIT)", 1: "lua (make JIT=0)", 2: "ljit.o (driver + stencil tables)", 3: "lua-stock"}
k = 0
for l in open(T + "/size").read().splitlines()[1:]:
  w = l.split()
  print("| %s | %s | %s | %s |" % (names.get(k, w[-1]), w[0], w[1], w[2])); k += 1
print()
print("## Start-up (`lua -e \"\"`, min of 20, microseconds; includes an `env -i` exec)\n")
print("| engine | min us |\n|:--|--:|")
for e in ("stock", "interp", "jit", "env"):
  v = [int(l.split()[0]) for l in open("%s/startup-%s" % (T, e))]
  print("| %s | %d |" % ({"env": "(env -i true alone)", "interp": "qlua-interp", "jit": "qlua-jit"}.get(e, e), min(v)))
PY
