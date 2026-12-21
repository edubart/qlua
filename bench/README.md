# Benchmarks

Benchmark suite used to measure the qlua interpreter/JIT against stock Lua 5.5
and LuaJIT 2.1. It is sized to be run constantly: a full run takes about 25 s
with the three reference engines (about 45 s with five), and timing one engine
while reusing saved numbers for the others takes 3-12 s.

## Quick start

```sh
bench/build-engines.sh                   # builds bench/.build/lua-stock (idempotent, --force rebuilds)
bench/run.sh --check                     # verify outputs agree across engines, print peak RSS (~8 s)
bench/run.sh --label m0-baseline         # time everything -> bench/results/m0-baseline.{tsv,md}
bench/run.sh --engines qlua-jit --reuse m0-baseline --label wip
                                         # time only qlua-jit; other columns copied from m0-baseline
bench/run.sh fib nbody                   # subset of benchmarks
bench/run.sh fib:30                      # pass size argument N=30 (row is named 'fib:30')
bench/run.sh --compare m0-baseline m1    # speedup table between two saved runs
```

Options: `--label L` (default: short git commit), `--runs N` (default 3),
`--engines a,b` (default: all in `engines.conf`), `--reuse REF` (see below),
`--cpu C` (default 2, a P-core on the i9-14900K; P-cores are 0-15, E-cores
16-31), `--dir DIR` (default `bench/`), `--check` (verify only). `--reuse`
and `--compare` accept labels or paths to `.tsv` files. Works from any
directory. Needs only bash, coreutils (`taskset`, `sha256sum`) and the stock
Lua; GNU `/usr/bin/time` is used by `--check` for peak RSS if present.

What a run does:

1. Pins itself (and so every engine) to CPU C with `taskset`.
2. For each benchmark, runs `--runs` rounds; a round runs every engine once,
   in `engines.conf` order. Interleaving matters: a transient disturbance
   (another process on the hyperthread sibling, say) then costs one sample of
   each engine instead of all samples of one engine; with all runs of an
   engine back to back, one cell came out 27% slow in a test (see Noise).
3. Times every run (wall clock, `$EPOCHREALTIME` around fork+exec+wait; the
   overhead is ~35 µs more than hyperfine's) and verifies every run: exit
   status 0, exactly one non-empty output line, byte-identical across engines
   and across runs. Any failure aborts the whole run with a non-zero exit and
   writes no results. There is no per-benchmark warmup run: measured, the
   first run of a benchmark is as fast as the others (mean deviation from the
   median -0.01% over 66 cells); only the very first benchmark of a run gets
   one untimed round, to wake the CPU up.
4. Writes `bench/results/LABEL.tsv` and `bench/results/LABEL.md` (printed to
   stdout), and the total wall time.

`--check` runs one untimed round per benchmark (under GNU time, for peak RSS)
and reports every failure instead of stopping at the first.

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
reuse a reference recorded recently (it takes 25 s), not one from last week.

Measured cost (i9-14900K, CPU 2, default `--runs 3`): full run 24 s with
stock, luajit-joff, luajit; 45 s with two more engines as slow as stock and
luajit-joff (stand-ins for qlua-interp and qlua-jit). Reuse runs: luajit only
3.3 s, an engine as slow as luajit-joff 8.9 s, one as slow as stock 12.1 s
(`--runs 2` cuts these by a third).

## Held-out set and ablation

`bench/held/*.lua` is a second suite written without knowledge of the JIT
(`bench/run.sh --dir bench/held ...`; baseline in `results/held-baseline.*`).
Tune on `bench/`, confirm on `bench/held/`.

`bench/ablate.sh` measures what each specialized JIT mechanism buys: cycles
(`perf stat -e cycles:u`, min of 3, CPU 12) of `./lua` with everything on
versus one mechanism off, for every benchmark of both suites, with the
geomean gain per suite and the benchmarks moving by more than 3%. Run-time
switches: `LUA_JIT_OFF=name[,name...]` (names in `JIT_OFF_LIST`,
`ljit_emit.h`); the table fast paths and the allocator pool are switched off
in ablation builds (`-DJIT_ABL_*`, `-DLUAI_NOPOOL`) that the script makes in
`bench/.build/ablate/`. A full run takes about 5 minutes; pass benchmark
names to run a subset (`--out` files can be merged with `--report`).

## Reading the table

- Engine columns: MIN wall-clock seconds over the runs (3 decimals).
- `E x vs stock` = stock_time / E_time; `E x vs luajit` = luajit_time / E_time.
  Greater than 1 means E is faster. Last row: geometric mean of each ratio
  column. The project goal is `qlua-jit x vs luajit` geomean > 1.
- A trailing `~` marks a noisy cell: stddev > 5% of median. With 3 runs this
  is a coarse flag; re-run (or use `--runs 10` on that benchmark) if a
  decision depends on it.
- `*` in a header: column reused from another label (footnote).
- `--compare A B` cells read `A_time→B_time Sx` with S = A_time / B_time
  (>1 means B is faster), per engine present in both runs, plus geomean. A
  `*` after a time means it was reused in that run, not measured.
- The TSV keeps every run's time (`times_s`), the median and stddev.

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
they build. Example:

```
qlua-interp=./lua
qlua-jit=./lua -jon
```

The `stock` engine is built from the pinned upstream commit (`STOCK_COMMIT` in
`build-engines.sh`) and must never change; it is also the Lua used to format
reports (`bench/lib/report.lua`).

## Benchmark contract

Each `bench/<name>.lua`:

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
