#!/usr/bin/env bash
# bench/coldscan.sh [LUA] [OUTDIR] -- which tier-1 stencils run their COLD
# part (ljitgen moves every block off GCC's fall-through trace there; the
# emitter packs the cold parts after the function's hot code, so a common
# path through it costs two taken jumps and depends on where earlier cold
# parts end).  Runs the core + ext programs (never validation) under
# LUA_JIT_STATS=2 (count stubs on every hot->cold jump, ljit.c) and lists
# each stencil whose cold part is entered on more than 5% of its entries:
# entries, cold entries, cold share, its share of all stencil entries,
# and the programs that enter its cold part most.  (POST companions count
# their CALL's entries; prologue and forwarded variants show 0 entries.)
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
L=${1:-$HERE/../lua}; L=$(cd "$(dirname "$L")" && pwd)/$(basename "$L")
O=${2:-$HERE/.build/coldscan}; rm -rf "$O"; mkdir -p "$O"
cd "$HERE"
ls ./*.lua held/*.lua | taskset -c "${CPUS:-16-19}" xargs -P "${JOBS:-4}" -I{} sh -c \
  'cd "$(dirname {})" && LUA_JIT_STATS=2 timeout 120 "$0" "$(basename {})" 2>&1 >/dev/null |
   grep "^\[jit\] stencil " > "$1/$(basename {} .lua).st"' "$L" "$O"
python3 -I - "$O" <<'PY'
import sys, glob, os, collections
H = collections.Counter(); C = collections.Counter(); P = collections.defaultdict(list)
files = sorted(glob.glob(sys.argv[1] + '/*.st'))
for f in files:
  b = os.path.basename(f)[:-3]
  for l in open(f):
    w = l.split(); st, h, c = w[2], int(w[4]), int(w[6]); H[st] += h; C[st] += c
    if c: P[st].append((c, b))
tot = sum(H.values()) or 1
print("%d stencil entries over %d programs" % (tot, len(files)))
rows = sorted((st for st in C if C[st] > 0.05 * H[st]), key=lambda st: -C[st])
print("%-24s %12s %12s %8s %8s  top programs" % ("stencil", "entries", "cold", "cold%", "share%"))
for st in rows:
  top = ", ".join("%s:%d" % (b, x) for x, b in sorted(P[st], reverse=True)[:3])
  print("%-24s %12d %12d %7.1f%% %7.3f%%  %s" % (st, H[st], C[st],
        100.0 * C[st] / H[st] if H[st] else float('inf'), 100.0 * H[st] / tot, top))
PY
