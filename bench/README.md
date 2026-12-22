# Benchmarks

Benchmark suites used to measure the qlua interpreter/JIT against stock Lua
5.5 and LuaJIT 2.1, a runner sized to be run constantly, and a profiler that
shows where qlua-jit spends its cycles across all of them.

## Suites

| suite | files | purpose |
|:---|:---|:---|
| `core` | `bench/*.lua` | the original twelve; the M0-M13 history is on these |
| `ext` | `bench/held/*.lua` | more programs, to judge optimizations across many kinds of code |
| `validation` | `bench/validation/*.lua` | held out: never profiled or tuned against, run only at milestones |
| `fresh` | `bench/fresh/*.lua` | study half of 20 programs written without knowledge of the JIT: may be read and profiled |
| `sealed` | `bench/sealed/*.lua` | the other half: **never read, profiled or tuned against**, as `validation` |

Default: `core` + `ext`; `--suite all` adds `validation`; `fresh` and
`sealed` run only when named (`--suite fresh`, `--suite sealed`). A suite whose
directory does not exist yet is skipped. Benchmarks are named
`suite/name` (`ext/foo`); a bare name is looked up in the selected suites.

### Fresh and sealed

Twenty programs that do what ordinary Lua programs do (10 numeric, 4 object
or data-structure code, 4 text processing, 2 mixed), written on 2026-12-21 by
an author who had not seen the JIT, its report, any result or any other
benchmark. Within each kind they were ordered by the md5 of the name and
dealt alternately to `fresh` (first) and `sealed` (second), so the two halves
are comparable: what is learned on `fresh` should show on `sealed`; a gain on
`fresh` alone is overfitting.

The rule for `sealed` is that of `validation`: nobody opens the files,
profiles them, looks at their JIT dumps or statistics, or changes the JIT
because of one of them. Only their times are looked at, at milestones, and a
wrong output is reported by `--check`. `bench/profile.sh` refuses both suites;
`bench/census.sh` and `bench/ablate.sh` do not cover them.

| kind | fresh | sealed |
|:---|:---|:---|
| numeric | `leastsq`, `montecarlo`, `neuralnet`, `odesolve`, `sunclock` | `cloth`, `fftfilter`, `imagefilter`, `polygeom`, `sensorstats` |
| object | `entities`, `roadroute` | `lrucache`, `tasksched` |
| text | `accesslog`, `markdown` | `csvreport`, `luaserial` |
| mixed | `scriptlang` | `ruleengine` |

Default sizes take 0.35-0.4 s under stock Lua on an E-core (CPUs 16-19 of the
i9-14900K, 4.4 GHz); the P-cores used by default are faster.

## Quick start

```sh
bench/build-engines.sh                   # builds bench/.build/lua-stock (idempotent, --force rebuilds)
bench/run.sh --check                     # verify outputs agree across engines, print peak RSS
bench/run.sh --label ref                 # time everything (core+ext, 5 engines, 4 jobs, cycles)
bench/run.sh --engines qlua-jit --reuse ref --label wip
                                         # DEV LOOP: time only qlua-jit, other columns from 'ref'
bench/run.sh --compare ref wip           # speedups, per suite and overall
bench/quick.sh A B                       # compare two lua binaries, core+ext, ~15 s
bench/run.sh fib nbody                   # subset of benchmarks
bench/run.sh fib:30                      # pass size argument N=30 (row is named 'fib:30')
bench/profile.sh --ref ref               # where qlua-jit's cycles go, per benchmark and category
```

Milestone run (the scoreboard in JIT_REPORT.md): every suite, sequential, wall time:

```sh
bench/run.sh --suite all --jobs 1 --metric wall --label mNN-name
```

Options: `--label L` (default: short git commit), `--runs N` (default 3),
`--engines a,b` (default: all in `engines.conf`), `--reuse REF` (see below),
`--suite S` (repeatable or comma-separated: core, ext, validation, all, fresh,
sealed),
`--jobs N` (default 4), `--cpus LIST` (default `2,4,6,12,14,0,8,10`: one
logical CPU per physical P-core; the first N are used), `--cpu C` (= `--jobs
1 --cpus C`, the old behaviour), `--metric cycles|wall` (default cycles),
`--dir DIR` (one suite named after DIR instead of `--suite`), `--check`
(verify only). `--reuse` and `--compare` accept labels or paths to `.tsv`
files. Works from any directory. Needs bash 5.1+, coreutils (`taskset`,
`sha256sum`), a C compiler (for `bench/lib/runperf.c`, built on first use)
and the stock Lua; GNU `/usr/bin/time` is used by `--check` for peak RSS if
present.

What a run does:

1. Runs up to `--jobs` benchmarks at the same time, each in a process pinned
   to its own physical P-core (never both hyperthread siblings).
2. For each benchmark, runs `--runs` rounds; a round runs every engine once,
   in `engines.conf` order. Interleaving matters: a transient disturbance
   then costs one sample of each engine instead of all samples of one engine.
3. Measures every run and verifies every run: exit status 0, exactly one
   non-empty output line, byte-identical across engines and runs (and equal
   to the `--reuse` reference). Any failure aborts the whole run with a
   non-zero exit and writes no results. The first benchmark on each CPU gets
   one untimed round, to wake the core up.
   With `--metric cycles` each run goes through `bench/.build/runperf`, which
   counts the run's user-mode cycles and instructions (the counters of `perf
   stat -e cycles:u,instructions:u`, opened directly with perf_event_open so
   no perf process adds ~5 ms of startup to the wall time) and its wall time.
   If the counters cannot be opened (perf_event_paranoid > 2) it warns and
   falls back to wall time. With `--metric wall` runs are timed by the shell
   (`$EPOCHREALTIME` around fork+exec+wait) as before.
4. Writes `bench/results/LABEL.tsv` and `bench/results/LABEL.md` (printed to
   stdout): one table per suite with its geomean row, and (with several
   suites) a table of per-suite and overall geomeans. Prints the total wall
   time.

`--check` runs one untimed round per benchmark (under GNU time, for peak RSS)
and reports every failure instead of stopping at the first.

Measured cost (i9-14900K, default `--runs 3`, 44 programs = 12 core + 20 ext
+ 12 validation): dev loop (`--engines qlua-jit --reuse REF`) 2.8 s for core
+ ext, 4.0 s with validation; full five-engine run of all three suites 36 s;
core alone with five engines 11-14 s (39 s with `--jobs 1`).

### Parallel jobs and the cycle metric (measured)

Core suite, five engines, `--jobs 1` (twice), 2, 4, 6; each cell's min
compared with the first `--jobs 1` run:

| run | wall: median abs. cell diff | cycles: median abs. cell diff | worst geomean-ratio drift, wall | worst geomean-ratio drift, cycles |
|:---|---:|---:|---:|---:|
| jobs 1 (repeat) | 0.47% | 0.26% | 1.4% | 0.95% |
| jobs 2 | 0.68% | 0.14% | 1.8% | 0.5% |
| jobs 4 | 0.92-0.97% | 0.19-0.26% | 3.8% | 1.7% |
| jobs 6 | 0.82% | 0.18% | 2.4% (one cell +106%) | 0.9% |

- No turbo drop up to 4 jobs on this machine: cycles/wall stayed at 5.54-5.57
  GHz for jobs 1, 2 and 4.
- Time sharing: in the jobs-6 run one CPU was shared with another process;
  `binarytrees` took 2x the wall time on every engine, but the same cycles
  (within 1%). Cycles only count while the program runs.
- Shared memory system: `sieve` (up to 122 MB) is bimodal per process on
  PUC-based engines (1.57 vs 1.96 Gcycles, +25%, in cycles and in wall time
  alike); with 4 jobs both jobs-4 runs got the slow mode on every PUC engine.
  Most of the jobs-4 geomean drift is this one benchmark.
- LuaJIT cells under 30 ms (`fib`, `spectralnorm`) vary by 4-8% in wall time
  but under 1% in cycles.

Choice: the default is `--jobs 4 --metric cycles` (geomeans within ~1-1.7%
of sequential, per-cell noise 0.2%, robust to other load), for the dev loop.
**The scoreboard stays on wall time, sequential** (`--jobs 1 --metric wall`):
cycles:u leave out kernel time, which differs between engines. On `sieve`,
LuaJIT spends much of its time in page faults: in cycles qlua-jit is 0.64x
LuaJIT, in wall time 0.81x (other benchmarks agree within ~5%, and qlua vs
stock within ~5%). Compare cycles with cycles of the same engine (before and
after a change), not across engines; when a results file without cycle
counts is involved, ratios fall back to wall time with a note.

### Reusing numbers (`--reuse REF`)

The development loop: `bench/run.sh --engines qlua-jit --reuse m0-baseline`
runs only the listed engines and copies every other engine's rows from
`bench/results/m0-baseline.tsv`, so the table still has the stock and luajit
columns and all ratio columns. Reused columns are marked with `*` in the
header (`stock (s)*`) and a footnote names the label; the TSV records the
source label per row (`src` column). The measured engine's output is checked
against the output REF recorded, so a wrong answer still fails loudly even
with a single engine.

Reuse is refused (error, nothing written) if a benchmark file changed since
REF was recorded: every row stores the first 16 hex digits of the sha256 of
the benchmark file (`hash`) and its output line (`output`). Changing a
benchmark's default N therefore invalidates every older reference: record a
new one with a full run. A size argument (`fib:30`) is part of the row name,
so it only matches a REF that used the same argument.

Numbers are only comparable on the same machine, CPU and similar conditions;
reuse a reference recorded recently (it takes ~30 s), not one from last week,
and with the same `--metric` and `--jobs`. Rows are matched by suite and name;
files written before suites existed are read as suite `core`.

### Small loops (`bench/loops.sh A B`)

A removal in tier 2 must also pass these: about sixty short loops in ordinary
styles (`bench/lib/loops.lua`).  Three pieces that made no difference on the
42 programs of core, ext and fresh turned out to be worth up to a factor of
two in such loops, and had to be put back.

### Two binaries (`bench/quick.sh A B`)

Runs `run.sh` (5 rounds, A and B interleaved, outputs checked, any `run.sh`
option may follow) on two lua executables and prints per program and as a
geomean the change from A to B in user-mode instructions and cycles. Cycles
that move by 2% or more are marked `*`, or `layout?` if the instructions did
not move with them (by a quarter as much, in the same direction): probably
code placement. Never runs `validation`. Noise, A/A
three times with `--cpus 0,2` (25 s each): geomean of cycles -0.22%, +0.09%
and -0.07%; most programs within 0.7%, the worst `richards` -3.3%, `fib`
-2.3%, `lzw` -1.6%, `eventsim` -1.7%. Programs with string-keyed tables
(`richards`, `eventsim`, `havlak`, `rbtree`) also vary by up to 2.5% in
instructions (hash seed, see Noise). A single mark is not a result: repeat,
or use `--runs 15`.

### Benchmarks and tests at the same time (`bench/lib/cpulock.sh`)

`run.sh`, `quick.sh`, `ablate.sh`, `metrics.sh` and `profile.sh` hold an
exclusive lock on the P-cores, one per user for all worktrees, so a second
benchmark waits for the first (at most `CPULOCK_WAIT`, default 1800 s, then
exit 75). Tests run on the E-cores and need no lock; with a P-core in
`GATE_CPUS` they share the lock among themselves but exclude benchmarks. The
lock is an flock on `/tmp/qlua-pcores-UID.lock`: the kernel drops it when the script and the program it was
running have ended, even after `kill -9`.

## Held-out set and ablation

`bench/held/*.lua` is a second suite written without knowledge of the JIT
(`bench/run.sh --dir bench/held ...`; baseline in `results/held-baseline.*`).
Tune on `bench/`, confirm on `bench/held/`.

`bench/ablate.sh` measures what each specialized JIT mechanism buys: cycles
(`perf stat -e cycles:u`, min of 3, CPU 12) of `./lua` with everything on
versus one mechanism off, for every benchmark of `core` and `ext`, with the
geomean gain per suite and the benchmarks moving by more than 3%. Run-time
switches: `LUA_JIT_OFF=name[,name...]` (names in `JIT_OFF_LIST`,
`ljit_emit.h`: t2, intr, intr2, selfcall, vararg, eqk). Ablation builds,
made by the script in `bench/.build/ablate/`: the table fast paths
(`-DJIT_ABL_NONCACHE`, `-DJIT_ABL_NOCLASS`, `-DJIT_ABL_NOARRAY`) and the
allocator of the `lua` executable (`RPMALLOC=0`: the C library's allocator
instead of srpmalloc, see `lrpalloc.c`). A full run takes about 5 minutes;
pass benchmark names to run a subset, `--only v1,v2` to run some variants
(`--out` files can be merged with `--report`).

## Reading the table

- Engine columns: MIN over the runs of millions of user-mode cycles
  (`(Mcyc)`, metric cycles) or wall-clock seconds (`(s)`, metric wall). The
  TSV always has the wall times (`min_s`, `times_s`), and with cycles also
  `min_mcyc`, `median_mcyc`, `stddev_mcyc`, `mcyc_s` and `minstr` (millions
  of instructions of the min-cycles run), and a `suite` column.
- `E x vs stock` = stock / E; `E x vs luajit` = luajit / E.
  Greater than 1 means E is faster. Last row of each suite table: geometric
  mean of each ratio column; the last table has the per-suite and overall
  geomeans. The project goal is `qlua-jit x vs luajit` geomean > 1 (wall
  time, milestone run).
- A trailing `~` marks a noisy cell: stddev > 5% of median. With 3 runs this
  is a coarse flag; re-run (or use `--runs 10` on that benchmark) if a
  decision depends on it.
- `*` in a header: column reused from another label (footnote).
- `--compare A B` cells read `A_time→B_time Sx` with S = A_time / B_time
  (>1 means B is faster), per engine present in both runs, plus geomean. A
  `*` after a time means it was reused in that run, not measured.
- The TSV keeps every run's time (`times_s`), the median and stddev.

## Profiler (`bench/profile.sh`)

```sh
bench/profile.sh --ref ref             # core + ext; --suite core, or benchmark names
```

For every benchmark (never `validation` or `sealed`), with the JIT on: five `perf record
-e cycles:u` runs (`--repeat`; the kernel caps sampling at 7000/s here) with
`LUA_JIT_DUMP`, whose per-prototype item lists and `regions.txt` (tier-2
code ranges) map JIT-code samples to their opcode or tier, and
one `LUA_JIT_STATS=1` run. Every sample goes to one category: `interp`
(luaV_execute), tier-1 code by opcode family (`t1.call`, `t1.table`,
`t1.arith` = arithmetic/compare/tests/loops, `t1.move` = moves/loads/upvalues,
`t1.other`), `t2`, `helpers` (luaJ_h_* and JIT entry/exit), `compiler`,
`gc`, `alloc` (lmem.c, l_alloc, libc's malloc family), `table` (ltable.c),
`string` (lstring.c), `strlib` (lstrlib.c), `ccall` (ldo.c, lapi.c,
lauxlib.c), `libs` (other libraries, libm), `libc` (the rest of libc: memcpy,
strtod, ...), `other`. Lua symbols are mapped to their source file by
scanning the `*.c` files, so the build needs no debug info.

Output (`bench/.build/profile/latest.{tsv,md}`, `--label L` to name it):
the benchmark x category matrix (% of cycles), the per-suite means, an
**opportunity ranking** (per category: sum over benchmarks of share x behind,
with behind = 1 - luajit/qlua-jit from `--ref`, 0 when ahead; categories that
cost time in many programs that are behind LuaJIT rank first), and per
benchmark the top 5 opcodes by tier-1 executions and the tier-2 statistics
with every rejected loop's reason and line ("why is this loop not in tier
2"). Runs 6 benchmarks at a time on P-cores; about 6 s for 32 programs.
Without `--ref` it picks the newest `bench/results/*.tsv` that has qlua-jit
and luajit. Needs `perf` with perf_event_paranoid <= 2.

## Loop and function census (`bench/census.sh`)

Where executed bytecodes run with respect to tier 2, per loop and per
function, over core + ext (never validation). Results of 2026-12-21:
`bench/results/t2-census.md`.

```sh
make                       # the JIT binary ./lua
bench/census.sh /tmp/c     # ~60 s -> /tmp/c/census.md, /tmp/c/abandon.md (+ raw <prog>.pcc / <prog>.jl)
```

Two sources, joined by `bench/census/census.lua`:

- an instrumented copy of the plain interpreter, built in `<outdir>/build`
  from the tree plus `bench/census/pcc.patch` and `pcc.h` (the tree itself is
  not modified): per-pc execution counts, callee per call site, argument and
  result types per function, receiver and value types per field access,
  integer keys inside or outside the array part. Output: `PCC_OUT=<file>`.
- the JIT with `LUA_JIT_LOOPS=<file>` (implies `LUA_JIT_STATS`): one `C` line
  per compiled function, `N` lines with tier-1 per-pc counts, and one `T` line
  per tier-2 candidate: `T id head end state entries deopt-miss deopt-arith
  deopt-table deopt-type why whypc R:<int regs>:<float regs> [pc:reason:count
  ...]` (state 1 compiled, 2 rejected or given up; `why` is `-` unless
  rejected; the pc:reason:count triples name the guards that failed).

Tables in `census.md`: per program the share in (a) tier 2, (b) rejected or
given-up candidates, (c) non-candidate loops by blocking class, (d) outside
loops; the opportunity map (blocking class -> programs, "any" and "sole");
what-if coverage for sets of classes; the function census (share, share
outside its own loops, opcode mix, observed argument/result types, how it is
called, size, leaf) and the shares (i) recursive, (ii) numeric-heavy, (iii)
small leaves called from loops, (iv) field-heavy methods, (v) numeric
signature; every loop with >= 0.5%; the guards of given-up regions; callees
and field accesses inside non-candidate loops.

`abandon.md` (`bench/census/abandon.lua`, results of 2026-12-21:
`bench/results/t2-abandon.md`): what tier 2 abandons, weighted by how often
the reason happens. The instrumented interpreter also records per loop
iteration which blocking pcs (outside tier 2's static whitelist) ran, and the
int/float tags of the frame at the first back-edge of every loop instance
(`L` lines). Tables: (1) for non-candidate loops, the share of iterations
free of each blocking class and the bytecodes that would become eligible if
blockers running on under 1% / 5% / 25% of iterations were region exits;
(2) rejected candidates by reason and pc; (3) deopting / given-up regions by
guard with the tier-1 continuation; (4) candidate loops whose entry types
vary between instances; (5) tier-1 bytecodes per mid-iteration exit.

`bench/census/entrycost.lua` measures one region entry + exit: an inner loop of
n iterations inside an outer loop, run with and without `LUA_JIT_OFF=t2`
(`lua entrycost.lua [total] [n]`).

## Metrics (`bench/metrics.sh`) and cold parts (`bench/coldscan.sh`)

```sh
bench/metrics.sh --cpu 8 --out bench/results/metrics-DATE.md   # ~3 min
bench/coldscan.sh                                              # ~1 min
```

`metrics.sh` runs every program of core, ext and validation once per
engine (stock, qlua-interp = `LUA_JIT=0`, qlua-jit), one at a time on one
P-core, and reports: peak RSS (getrusage through `runperf`) with geomean
ratios to stock; for qlua-jit, from one more run under `LUA_JIT_STATS=1`,
Protos and tier-2 regions compiled, tier-1 and tier-2 code bytes, JIT data
bytes, time spent compiling (stats-only timers around `compile` and
`luaJ_h_t2enter` in ljit.c; zero cost with stats off) in ms and as a share
of the plain run's wall time, and code bytes per bytecode instruction; the
`size` of `lua`, of a `make JIT=0` build of the same tree and of `ljit.o`;
start-up of `lua -e ""` (min of 20). Validation programs are run, never
read. Latest: `results/metrics-2026-12-21.md`.

`coldscan.sh` answers "which stencils run their cold part": under
`LUA_JIT_STATS=2` every jump from a tier-1 stencil's hot part into its cold
part goes through a count stub, and the script lists, over core + ext,
each stencil whose cold part is entered on more than 5% of its entries
(entries, cold entries, cold share, share of all entries, top programs).
A common path through a cold part costs two taken jumps and depends on
where earlier cold parts end (the binarytrees/NEWTABLE placement effect).

## Noise

Measured with back-to-back default full runs (3 engines, 36 cells), 4 runs
with governor `powersave`/EPP `balance_performance` and 3 with
`performance`/`performance` (same times and same noise under both): the
spread of a cell's min time across runs (max/min - 1) has median 0.45%; about
30 of 36 cells stay under 2%; the worst cells are stock `richards` (4-4.6%)
and `nbody` (3-3.3%), LuaJIT `fib` (2.5-5.7%, bimodal per process) and LuaJIT
`strings`/`heapsort`/`binarytrees` and luajit-joff `binarytrees`/`strings`
(2-3.4%). The geomean ratios varied by at most 0.01 across all 7 runs.

**Differences below ~2% on a single benchmark are noise (below ~5% for
`richards`/`nbody` on PUC-Lua-based engines and up to ~6% for small LuaJIT
cells such as `fib`); a 1% change of a geomean is real.**

Known sources:

- Hash-seed lottery: PUC Lua seeds its string hash from the address of a
  stack variable (ASLR) and `time()`, so the collision pattern of
  string-keyed tables changes every process. On `nbody` and `richards`,
  stock Lua's instruction count varies by ~3% between processes and the time
  by up to ~8%; the min of 3 runs picks the luckiest seed. `setarch -R`
  (no ASLR) does not help: `time()` still changes the seed every second
  (measured: no improvement). Building with a fixed seed
  (`-D'luai_makeseed()=...'`) removes it (spread 0.1-0.4%) but lands on an
  arbitrary seed (2-4% slower than a lucky one) and is only fair if every
  PUC-derived engine uses the same seed, so it is not done. Any qlua engine
  that keeps PUC's seeding has the same noise on these two benchmarks.
- LuaJIT varies per process too (trace formation, GC, randomized string
  hashing and machine-code placement): 2-5% on `fib`, `heapsort`, `strings`;
  `setarch -R` does not help.
- CPU 2 shares a physical core with CPU 3 (hyperthread sibling), and the L3
  with everything else: a busy CPU 3 slows single runs by 5-10%. Interleaving
  plus the min filters out short hits; avoid heavy jobs on the machine while
  measuring (the TSV records the load average).

## Adding an engine

Add one line `name=command` to `bench/engines.conf` (columns appear in file
order). The command is split on whitespace; the benchmark path and optional N
are appended. A first word containing `/` is relative to the repo root,
otherwise it is looked up in `PATH`. Engines whose binary does not exist are
skipped with a warning, so `qlua-interp`/`qlua-jit` lines can be added before
they build. Example (the qlua engines are wrappers around `./lua` that set
or clear the `LUA_JIT*` variables):

```
qlua-interp=bench/qlua-interp
qlua-jit=bench/qlua-jit
```

The `stock` engine is built from the pinned upstream commit (`STOCK_COMMIT` in
`build-engines.sh`) and must never change; it is also the Lua used to format
reports (`bench/lib/report.lua`).

## Benchmark contract

Each benchmark (`bench/<name>.lua`, `bench/held/<name>.lua`, `bench/validation/<name>.lua`, and the
same in `bench/fresh/` and `bench/sealed/`):

1. Is invoked as `<engine> bench/<name>.lua [N]`. The default N is calibrated
   so stock Lua 5.5 takes 0.30-0.45 s pinned to CPU 2
   (`taskset -c 2 bench/.build/lua-stock bench/x.lua`), and LuaJIT (JIT on)
   at least ~17 ms. Benchmarks whose work grows in coarse steps repeat the
   problem a fixed number of times to land in the window (fannkuch).
2. Runs unmodified on Lua 5.5 and LuaJIT 2.1 with byte-identical output: Lua
   5.1 syntax only (no `//`, bitwise operators, `<const>`/`<close>`, integer-only
   library functions); `local unpack = table.unpack or unpack`; every number is
   printed via `string.format('%d', ...)` or `'%.6f'`-style, never plain
   `print`/`tostring`; integers stay below 2^53, no wraparound.
3. Is deterministic: no `os.time`, `os.clock`, `math.random` (use an LCG such as
   `seed = (seed * 16807) % 2147483647`), no dependence on `pairs()` order.
4. Prints exactly one line (no tabs), a checksum depending on all the work
   (e.g. `fib 9227465`). No other output.
5. Is natural, idiomatic, self-contained Lua (no `require`, ~40-200 lines)
   stressing the area it is named for.
6. Uses under ~500 MB peak memory (`--check` prints the peak RSS).

Default sizes and times (min of 3, CPU 2, 2026-12-20):

| bench | default N | stock (s) | luajit -joff (s) | luajit (s) |
|:---|:---|---:|---:|---:|
| binarytrees | 15 | 0.391 | 0.237 | 0.154 |
| closures | 115 | 0.302 | 0.199 | 0.122 |
| fannkuch | 9 (solved 3 times) | 0.299 | 0.243 | 0.065 |
| fib | 35 | 0.316 | 0.241 | 0.029 |
| heapsort | 3 (arrays of 150000) | 0.294 | 0.234 | 0.106 |
| json | 37 | 0.303 | 0.270 | 0.188 |
| mandelbrot | 680 | 0.309 | 0.183 | 0.034 |
| nbody | 350000 | 0.314 | 0.183 | 0.025 |
| richards | 20 | 0.311 | 0.216 | 0.045 |
| sieve | 18 | 0.298 | 0.281 | 0.104 |
| spectralnorm | 720 | 0.443 | 0.334 | 0.018 |
| strings | 200 | 0.297 | 0.203 | 0.122 |

Most sit at the low end of the window because the time budget (full run
with five engines under 60 s, single-engine reuse run around 10 s) binds;
binarytrees (coarse: N+1 doubles the work) and spectralnorm (LuaJIT is ~25x
faster, so it needs more work to stay near 20 ms) are higher.
