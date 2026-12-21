# qlua JIT progress report

## Goal

qlua adds a copy-and-patch JIT and a faster interpreter to Lua 5.5.
The target is a geomean wall time below LuaJIT's (JIT on) on the suite in `bench/`.
It must have no third-party runtime dependencies, be self-contained like Lua and LuaJIT, run on any amd64, and later extend to arm64 and riscv64.

## Machine and method

- CPU: Intel Core i9-14900K. P-cores are logical CPUs 0-15 and E-cores are 16-31. All runs are pinned to CPU 2, a P-core whose hyperthread sibling is CPU 3.
- Kernel: Linux 7.3.9-arch1-1. cpufreq driver: intel_pstate, turbo on. The governor is not ours to set (no sudo). The M0 baseline ran under `performance` with EPP `performance`; earlier in the day it was `powersave`/`balance_performance`. Times and noise were the same under both (see `bench/README.md`). The TSV records the governor for every run.
- Toolchain: gcc 16.2.1 (20260810). Reference LuaJIT: system `luajit`, 2.1.1795877850.
- Stock Lua is built by `bench/build-engines.sh` from the pinned commit `febad3d2`, using its own makefile (`gcc -O2`, `-DLUA_USE_LINUX`, no `ltests`). It is byte-identical to `./lua` built from the untouched tree.
- Timing: wall clock per process, min of 3 runs. A round runs every engine once in turn (interleaved), so a disturbance costs one sample of each engine instead of all samples of one. Every run's output is checked: exit 0, one line, identical across engines and runs.
- Suite cost: the full default run (12 benchmarks, 3 engines) takes 24.1 s, measured twice (24.06 s and 24.21 s). It is expected to be about 45 s once qlua-interp and qlua-jit are added.
- Noise floor: we compared two back-to-back full runs. The geomeans were identical (1.00x on every engine column). The median per-cell difference was 0.2%. The worst cell was LuaJIT `binarytrees` at 8.0% (0.153 s vs 0.166 s). Next were LuaJIT `fib` at 3.5% and stock `richards` at 2.4%. Every other cell was below 2%. LuaJIT `binarytrees` varies between processes: 15 separate runs ranged from 0.164 s to 0.212 s, while stock stays within about 2%. Treat single-benchmark differences under 2% as noise. On PUC-based engines, treat `richards`/`nbody` under 5% as noise. On LuaJIT cells, treat differences under about 8% as noise. A 1% change in a geomean is real.
- Background load during M0: the 1-minute load average was about 2.3-2.9. Most of it came from an unrelated process at 100% CPU, confined to E-cores 16-31. CPUs 2 and 3 were idle.

Reproduce:

```sh
bench/build-engines.sh
bench/run.sh --label m0-baseline            # full suite, all engines -> bench/results/m0-baseline.{tsv,md}
bench/run.sh --compare m0-baseline <label>  # speedups between two saved runs
bench/run.sh --engines qlua-jit --reuse m0-baseline --label wip   # time one engine, reuse the others
```

Correctness (see the M0 entry for why stdin is a pipe and why `_port` is needed on this machine):

```sh
make -j && (cd testes/libs && make -s)
cd testes && ulimit -S -s 1100 && : | ../lua -W all.lua                  # full; fails only at files.lua:814 here (environment)
cd testes && ulimit -S -s 1100 && : | ../lua -e "_port=true" -W all.lua  # must end with 'final OK'
```

## Engines

- `stock`: unmodified upstream Lua 5.5.1 at commit `febad3d2`, built by `bench/build-engines.sh` (`bench/.build/lua-stock`). It is the fixed baseline and never changes.
- `luajit-joff`: LuaJIT 2.1 with the JIT disabled (`luajit -joff`). This is LuaJIT's hand-written assembly interpreter, the bar for qlua-interp.
- `luajit`: LuaJIT 2.1 with its trace JIT on. This is the bar for qlua-jit.
- `qlua-interp` (to be added): this tree's interpreter with the JIT off.
- `qlua-jit` (to be added): this tree with the copy-and-patch JIT on.

## Benchmarks

All are in `bench/`. The default N gives about 0.3-0.45 s on stock.

- `binarytrees`: small-table allocation, recursion, GC pressure. N=15.
- `closures`: closure creation, upvalues, higher-order map/filter/reduce, varargs. N=115.
- `fannkuch`: small integer arrays, permutations, tight swap loops. N=9, solved 3 times.
- `fib`: naive recursive Fibonacci, so call/return overhead and integer arithmetic. N=35.
- `heapsort`: array reads/writes in heapsort, plus a quicksort with a Lua comparator. N=3 passes over 150000 elements.
- `json`: pure-Lua JSON encode/decode, so string building, string scanning and table construction. N=37.
- `mandelbrot`: pure floating-point loops, no allocation. N=680 (N x N grid).
- `nbody`: float arithmetic and string-keyed field access on small tables, `math.sqrt`. N=350000 steps.
- `richards`: OOP-style OS simulation with metatables, method calls and field access. N=20 iterations.
- `sieve`: boolean array writes, numeric for-loops with step. N=18 sieves up to 1e6.
- `spectralnorm`: nested float loops with a small function call in the inner loop, array access. N=720.
- `strings`: string library (concat, `table.concat`, format, sub/byte/find/gsub/rep/upper), word counts. N=200.

## Scoreboard

Geomean ratios over the 12 benchmarks. A ratio above 1 means qlua is faster. "wins vs luajit" counts benchmarks where qlua-jit beats LuaJIT (JIT on) by more than the noise floor.

| milestone | date | commit | testes | qlua-interp vs stock | qlua-jit vs stock | qlua-jit vs luajit-joff | qlua-jit vs luajit | wins vs luajit (n/12) |
|:---|:---|:---|:---|---:|---:|---:|---:|---:|
| M0 baseline | 2026-12-20 | febad3d2 (+bench/) | full: env-fail at files.lua:814 only; `_port`: final OK | — | — | — | — | — |
| M2 tier-1 JIT | 2026-12-20 | 1be67e40 (+M2 files) | `_port` final OK (JIT off, thr0); gate --full ALL PASS | 0.97 | 1.72 | 1.25 | 0.35 | 0 |
| M3 tier-1 perf round | 2026-12-20 | 2bb9f9c3 (+report) | `_port` final OK (JIT off, thr0, `make JIT=0`); gate --full ALL PASS | 1.03 | 2.05 | 1.49 | 0.42 | 0 |
| M5 tier-1 perf round 2 | 2026-12-20 | 88089549 (+report) | `_port` final OK (JIT off, thr0, exit stress); gate --full ALL PASS | 1.05 | 2.24 | 1.62 | 0.46 | 0 |
| M6 perf round 3 | 2026-12-20 | 1a12325b (+report) | `_port` final OK (JIT off, thr0, exit stress); gate --full ALL PASS | 1.13 | 2.52 | 1.83 | 0.52 | 3 |
| M7 tier 2 merged | 2026-12-20 | HEAD of this entry | `_port` final OK (JIT off, thr0, exit stress, tier 2 off); gate --full ALL PASS | 1.13 | 2.74 | 1.99 | 0.56 | 3 |
| M9 perf round 4 | 2026-12-20 | HEAD of this entry | `_port` final OK (JIT off, thr0, exit stress, tier 2 off); gate --full ALL PASS | 1.09 | 2.92 | 2.12 | 0.60 | 3 |
| M8 tier 2 v2 | 2026-12-20 | HEAD of this entry | `_port` final OK (JIT off, thr0, exit stress, tier 2 off); gate --full ALL PASS | — | 3.13 | 2.27 | 0.64 | 4 |
| M10 perf round 5 | 2026-12-20 | HEAD of this entry | `_port` final OK (JIT off, thr0, exit stress, tier 2 off); gate --full ALL PASS | 1.15 | 3.36 | 2.43 | 0.69 | 4 |
| M11 tier 2 v3 | 2026-12-20 | HEAD of this entry | `_port` final OK (JIT off, thr0, exit stress, tier 2 off); gate --full ALL PASS | 1.18 | 3.60 | 2.61 | 0.74 | 4 |
| M12 audit + native recursion | 2026-12-20 | HEAD of this entry | `_port` final OK (JIT off, thr0, exit stress, tier 2 off, rec depth 1); gate --full ALL PASS; stock comparison clean | 1.16 | 3.72 | 2.70 | 0.76 | 4 |
| M13 tier 2 v4 | 2026-12-20 | HEAD of this entry | `_port` final OK (JIT off, thr0, exit stress, tier 2 off); gate --full ALL PASS; stock comparison clean | 1.16 | 3.78 | 2.74 | 0.77 | 4 |

Gap to close: LuaJIT (JIT on) is 4.88x faster than stock (geomean), and `luajit -joff` is 1.38x faster. qlua-jit must beat 4.88x vs stock to reach the goal. qlua-interp's bar is 1.38x.

## Milestone log

### M0 — baseline (2026-12-20)

Benchmark suite and reference numbers. No engine code changed. Source: `bench/results/m0-baseline.md`. The run took 24.1 s.

commit febad3d2 (dirty: uncommitted bench/) · Intel(R) Core(TM) i9-14900K · cpu 2 pinned · governor performance / epp performance · 2026-12-20T18:42:14-03:00

| bench | stock (s) | luajit-joff (s) | luajit (s) | luajit-joff x vs stock | luajit x vs stock | stock x vs luajit | luajit-joff x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 1.64 | 2.53 | 0.39 | 0.65 |
| closures | 0.301 | 0.198 | 0.125 | 1.52 | 2.42 | 0.41 | 0.63 |
| fannkuch | 0.299 | 0.243 | 0.065 | 1.23 | 4.56 | 0.22 | 0.27 |
| fib | 0.316 | 0.241 | 0.030 | 1.31 | 10.71 | 0.09 | 0.12 |
| heapsort | 0.292 | 0.234 | 0.107 | 1.25 | 2.72 | 0.37 | 0.46 |
| json | 0.301 | 0.269 | 0.185 | 1.12 | 1.63 | 0.61 | 0.69 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 1.69 | 9.05 | 0.11 | 0.19 |
| nbody | 0.304 | 0.183 | 0.025 | 1.66 | 12.34 | 0.08 | 0.13 |
| richards | 0.314 | 0.218 | 0.045 | 1.44 | 7.06 | 0.14 | 0.20 |
| sieve | 0.301 | 0.280 | 0.103 | 1.07 | 2.92 | 0.34 | 0.37 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 1.32 | 24.79 | 0.04 | 0.05 |
| strings | 0.296 | 0.201 | 0.121 | 1.47 | 2.44 | 0.41 | 0.60 |
| **geomean** |  |  |  | **1.38** | **4.88** | **0.20** | **0.28** |

Times are the min wall-clock seconds of 3 runs. 'x vs B' = B_time / engine_time (>1 means faster than B).

Testes, on the untouched tree (`./lua` is byte-identical to `lua-stock`):

- Ran: `make -j` (ok), then `cd testes/libs; make -s` (ok, 5 `.so` built), then `cd testes && ulimit -S -s 1100 && time ../lua -W all.lua`.
- With stdin at `/dev/null` (as in this agent environment), it fails at `files.lua:88` after 3.95 s. The test expects `io.stdin:seek("set", 1000)` to fail, which only holds when stdin is a terminal or pipe. `/dev/null` is seekable.
- With stdin from a pipe (`: | ../lua -W all.lua`), every file before files.lua passes (main, gc, db, calls, strings, literals, tpack, attrib, gengc, locals, constructs, code, big, cstack, nextvar, pm, utf8, api, memerr, events, vararg, closure, coroutine, goto, errors, math, sort, bitwise, verybig). It then fails at `files.lua:814` after 3.92 s, in the `io.popen`/`os.execute` status test for `sh -c 'kill -s HUP $$'`. That test expects `"exit"`, i.e. that the outer `/bin/sh` survives and exits with 129. Here `/bin/sh` is bash 5.3.20, which execs the last command of a `-c` string in place, so the HUP kills the process popen waits on and Lua reports `"signal", 1`. Busybox ash, tried as `/bin/sh` in a user namespace, behaves the same. This is an environment issue, not a Lua bug. files.lua is the last file in all.lua.
- With `: | ../lua -e "_port=true" -W all.lua` (skips non-portable tests), the run ends with `final OK` after 2.82 s.
- Gate for later milestones: the `_port` run must end with `final OK`, and the full piped run must fail only at `files.lua:814`.

Observations:

- LuaJIT's JIT gains most over stock on numeric and call-heavy code: spectralnorm 24.8x, nbody 12.3x, fib 10.7x, mandelbrot 9.1x, richards 7.1x.
- It gains least where time goes to allocation, GC and the string library: json 1.63x, closures 2.42x, strings 2.44x, binarytrees 2.53x. Over its own interpreter, the JIT adds only 1.45-1.66x on these four.
- LuaJIT's interpreter alone beats stock everywhere (geomean 1.38x). Its lead is largest on mandelbrot (1.69x), nbody (1.66x) and binarytrees (1.64x), and smallest on sieve (1.07x) and json (1.12x). On sieve and json, a faster interpreter loop alone will not gain much.
- spectralnorm and fib will be the hardest for a method JIT. LuaJIT's traces inline the small function `A(i,j)` into the inner loop, and record fib's recursion as traces, which skips the generic call/return path. A method JIT pays a full Lua call per element or per fib node unless it inlines or makes calls very cheap.
- nbody and mandelbrot need floats kept unboxed in registers across loop iterations. nbody also needs constant string-key field lookups (`b.x`) reduced to fixed slot loads, as LuaJIT's HREFK does. Plain copy-and-patch stencils that load and store every value through the Lua stack will lose here.
- The realistic early wins against LuaJIT are json, strings, closures and binarytrees. There LuaJIT is only 1.6-2.5x faster than stock, and gains come from the runtime (allocation, GC, table and string code) as much as from code generation.

### M2 — tier-1 baseline JIT (2026-12-20)

All six opcode families (call, load, arith, cmp, table, loop) merged on top of the M1 core. Source: `bench/results/m2-tier1.md` (stock, luajit-joff and luajit reused from m0-baseline; qlua measured on CPU 2). The run took 19.8 s.

| bench | stock (s) | qlua-interp (s) | qlua-jit (s) | luajit-joff (s) | luajit (s) | interp x vs stock | jit x vs stock | jit x vs luajit-joff | jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.390 | 0.277 | 0.238 | 0.153 | 1.00 | 1.40 | 0.86 | 0.55 |
| closures | 0.301 | 0.278 | 0.158 | 0.198 | 0.125 | 1.08 | 1.90 | 1.25 | 0.79 |
| fannkuch | 0.299 | 0.349 | 0.141 | 0.243 | 0.065 | 0.85 | 2.12 | 1.72 | 0.47 |
| fib | 0.316 | 0.313 | 0.111 | 0.241 | 0.030 | 1.01 | 2.85 | 2.17 | 0.27 |
| heapsort | 0.292 | 0.339 | 0.159 | 0.234 | 0.107 | 0.86 | 1.84 | 1.47 | 0.68 |
| json | 0.301 | 0.318 | 0.275 | 0.269 | 0.185 | 0.95 | 1.09 | 0.98 | 0.67 |
| mandelbrot | 0.310 | 0.307 | 0.131 | 0.183 | 0.034 | 1.01 | 2.36 | 1.40 | 0.26 |
| nbody | 0.304 | 0.308 | 0.236 | 0.183 | 0.025 | 0.99 | 1.29 | 0.78 | 0.10 |
| richards | 0.314 | 0.316 | 0.230 | 0.218 | 0.045 | 1.00 | 1.37 | 0.95 | 0.19 |
| sieve | 0.301 | 0.302 | 0.190 | 0.280 | 0.103 | 1.00 | 1.59 | 1.47 | 0.54 |
| spectralnorm | 0.443 | 0.450 | 0.161 | 0.335 | 0.018 | 0.98 | 2.74 | 2.08 | 0.11 |
| strings | 0.296 | 0.296 | 0.254 | 0.201 | 0.121 | 1.00 | 1.16 | 0.79 | 0.48 |
| **geomean** |  |  |  |  |  | **0.97** | **1.72** | **1.25** | **0.35** |

Gate: `testes-jit/gate.sh --full` ALL PASS (release, ltests, asan, hardstack x off/thr0/exit), 14.8 s. `diff.sh` 101 cases ALL SAME. `fuzz.sh` 200/200 ok. Upstream suite (`_port`, piped stdin) ends with `final OK` at `LUA_JIT_THRESHOLD=0`. The benchmark runner verified every output.

Opcodes: 84 of 85 have native stencils. Only EXTRAARG has none; it is consumed by LOADKX, NEWTABLE and SETLIST. `LUA_JIT_STATS` shows 0 exits in all four slowest benchmarks. No stencil was disabled.

- The merge was clean. The only core change was the call family's `if (p->sizek > 0)` guard on the constant-pool `memcpy` in `ljit.c` (UBSan, `p->k == NULL`).
- qlua-jit is 1.72x faster than stock and 1.25x faster than `luajit -joff` (geomean). It is 0.35x LuaJIT and wins no benchmark yet.
- qlua-interp is 0.97x stock. fannkuch (0.85x) and heapsort (0.86x) are slower than stock with the JIT off; this needs a look at the interpreter-side JIT hooks.
- nbody and richards spend 30-50% of their time in out-of-line table calls (`luaH_getshortstr`, `luaH_psetshortstr`; for richards also `luaV_finishget`, `luaH_get`, `luaT_gettm_` from SELF/GETFIELD that go through an `__index` table, and `luaD_pretailcall`). Next step: inline GETFIELD/SETFIELD with a KC_HASH slot prediction, and a fast path for `__index`-table chains.
- spectralnorm and mandelbrot spend over 99% of their time in stencil code, with no exits and no helpers. The cost is the per-instruction load/type-check/store through the Lua stack (no values kept in registers) and, for spectralnorm, a full CALL/RETURN1 per element (20.7M calls). The next steps are tier-2 register-held floats and integers in loops, and cheaper call/return or inlining of small leaf functions.

### M3 — tier-1 performance round (2026-12-20)

Four tracks (calls, tables, emit, runtime) merged on top of M2, in that order, one at a time, with `testes-jit/gate.sh` after each merge. Every merge was clean: the tracks touched disjoint files. Source: `bench/results/m3-tier1-perf.md` (stock, luajit-joff and luajit reused from m0-baseline; qlua measured on CPU 2 at merge commit 2bb9f9c3). The run took 17.8 s..

| bench | stock (s) | qlua-interp (s) | qlua-jit (s) | luajit-joff (s) | luajit (s) | interp x vs stock | jit x vs stock | jit x vs luajit-joff | jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.282 | 0.159 | 0.238 | 0.153 | 1.38 | 2.45 | 1.50 | 0.97 |
| closures | 0.301 | 0.287 | 0.135 | 0.198 | 0.125 | 1.05 | 2.24 | 1.47 | 0.93 |
| fannkuch | 0.299 | 0.297 | 0.121 | 0.243 | 0.065 | 1.01 | 2.47 | 2.01 | 0.54 |
| fib | 0.316 | 0.337 | 0.098 | 0.241 | 0.030 | 0.94 | 3.22 | 2.45 | 0.30 |
| heapsort | 0.292 | 0.291 | 0.137 | 0.234 | 0.107 | 1.00 | 2.14 | 1.71 | 0.78 |
| json | 0.301 | 0.291 | 0.251 | 0.269 | 0.185 | 1.04 | 1.20 | 1.07 | 0.74 |
| mandelbrot | 0.310 | 0.313 | 0.131 | 0.183 | 0.034 | 0.99 | 2.37 | 1.40 | 0.26 |
| nbody | 0.304 | 0.300 | 0.196 | 0.183 | 0.025 | 1.01 | 1.55 | 0.93 | 0.13 |
| richards | 0.314 | 0.311 | 0.140 | 0.218 | 0.045 | 1.01 | 2.24 | 1.55 | 0.32 |
| sieve | 0.301 | 0.298 | 0.179 | 0.280 | 0.103 | 1.01 | 1.68 | 1.56 | 0.58 |
| spectralnorm | 0.443 | 0.460 | 0.148 | 0.335 | 0.018 | 0.96 | 2.98 | 2.25 | 0.12 |
| strings | 0.296 | 0.300 | 0.248 | 0.201 | 0.121 | 0.99 | 1.19 | 0.81 | 0.49 |
| **geomean** |  |  |  |  |  | **1.03** | **2.05** | **1.49** | **0.42** |

Speedup versus M2 (`bench/run.sh --compare m2-tier1 m3-tier1-perf`, M2 time / M3 time):

| bench | qlua-interp | qlua-jit |
|:---|---:|---:|
| binarytrees | 1.38 | 1.75 |
| closures | 0.97 | 1.17 |
| fannkuch | 1.18 | 1.16 |
| fib | 0.93 | 1.13 |
| heapsort | 1.16 | 1.16 |
| json | 1.09 | 1.10 |
| mandelbrot | 0.98 | 1.01 |
| nbody | 1.03 | 1.20 |
| richards | 1.01 | 1.64 |
| sieve | 1.01 | 1.06 |
| spectralnorm | 0.98 | 1.09 |
| strings | 0.99 | 1.03 |
| **geomean** | **1.05** | **1.19** |

What each track changed:

- Calls (`ljit_s_call.c`, `ljit_r_call.c`): the CALL fast path has no stack frame; the slow path is tail-called into a `preserve_none` helper `luaJ_h_callslow`. Compiled Lua callees return straight to the caller's CONT. TAILCALL is native for compiled Lua callees with no upvalues to close (`luaJ_h_tailslow` covers the rest and replaces `luaJ_h_tailcall`).
- Tables (`ljit_s_table.c`): GETFIELD/SELF/GETTABUP inline the short-string chain walk from the KC_HASH main position, plus the class idiom (`__index` is a plain table with no further metatable). SETFIELD/SETTABUP set live keys and safe dead keys inline with the GC barrier. GETTABLE/GETI/SETTABLE/SETI have array-part fast paths; an absent key in a table with no metatable reads nil inline.
- Emit (`lvm.c`, `ljit.c`, `ljit.h`): the interpreter's JIT hooks are one test at `returning` that calls the cold `luaJ_hotentry` (replaces `luaJ_hotcall`). This fixed the M2 interpreter regression on fannkuch (0.85x to 1.01x stock) and heapsort (0.86x to 1.00x). The planned peephole and stencil branch-shape work was not started.
- Runtime (`lauxlib.c`, `lstring.c`): `luaL_newstate` installs a pooled small-object allocator (32 classes of 16 bytes up to 512 bytes, 64 KB chunks, no block header); ltests and asan builds keep their own allocators. `internshrstr` compares the stored hash before length and `memcmp`.

New differential cases: `call_tail_fast.lua`, `table_fastpaths.lua`, `rt_alloc_pool.lua`.

Gate on the merged tree: `testes-jit/gate.sh` ALL PASS after each of the four merges. `gate.sh --full` ALL PASS (release, ltests, asan, hardstack x off/thr0/exit). `diff.sh` 104 cases ALL SAME. `fuzz.sh` 200/200 ok. The upstream suite (`_port`, piped stdin) ends with `final OK` under `LUA_JIT_THRESHOLD=0`, under `LUA_JIT=0`, and in a scratch copy built with `make JIT=0`. The benchmark runner verified every output. Nothing was dropped.

Claimed gains versus the merged result:

- The calls, tables and runtime gains add up as claimed or better. richards went from 0.230 to 0.140 s (tables 0.154 plus the TAILCALL work). binarytrees went from 0.277 to 0.159 s, almost all from the allocator. closures went from 0.158 to 0.135 s.
- nbody is 0.196 s (confirmed by a second run at 0.195 s). The tables track measured 0.180 s on CPU 6 under load. Its cycle counts (1328M to 1054M, -21%) match the 1.20x seen here, so the 0.180 s wall time did not reproduce on CPU 2.
- qlua-interp fib is 0.94x stock (M2: 1.01x) and spectralnorm 0.96x. The emit track reported this. Its own fix only changed fannkuch and heapsort.
- mandelbrot did not move (1.01x), because no track changed the arithmetic or compare stencils.

Benchmarks ahead of LuaJIT (JIT on): none. binarytrees (0.97x) and closures (0.93x) are within 3-7%. qlua-jit now beats `luajit -joff` on 10 of 12 (all but nbody 0.93x and strings 0.81x).

Top remaining bottlenecks:

- Numeric loops (mandelbrot, spectralnorm, nbody, fannkuch): every value is loaded, type-checked and stored through the Lua stack. The parallel specializing tier is meant to remove this. Compare stencils still jump twice (jcc to a local `jmp TARGET`), and the integer arithmetic path ends in an internal `jmp CONT`. The emitter peephole planned for the emit track is still open.
- Calls: fib runs about 96 instructions per invocation (CALL about 28, RETURN1 about 20, entry about 7). The next steps are a second entry point that skips the missing-parameter check, and dropping `savedpc` and the `ci->next` checks. C builtins (`math.sqrt` in nbody) still go through `luaD_precall` and `luaD_poscall`.
- Tables: about 30% of field probes in nbody and richards are off their main position. A per-site cached node index is the next step. SETFIELD/GETTABLE stencils still have a `sub/add rsp` frame on the fast path.
- Strings and json: the pattern matcher (`match`, `singlematch`, `classend`: 12-17%), C-function call overhead (8-9%) and `table.concat`/`luaL_addvalue`.
- binarytrees: GC (traverse, sweep, free) plus `luaH_resize` for fresh tables (about 5%).

### M5 — tier-1 performance round 2 (2026-12-20)

Four parallel tracks, merged without conflicts. Source: `bench/results/m5-perf-round2.md` (run took 17 s; stock and LuaJIT columns reused from `m0-baseline`).

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.289 | 0.169 | 1.64 | 2.53 | 1.35 | 2.30 | 0.39 | 0.65 | 0.53 | 0.91 |
| closures | 0.301 | 0.198 | 0.125 | 0.288 | 0.133 | 1.52 | 2.42 | 1.05 | 2.27 | 0.41 | 0.63 | 0.43 | 0.94 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.297 | 0.115 | 1.23 | 4.56 | 1.00 | 2.59 | 0.22 | 0.27 | 0.22 | 0.57 |
| fib | 0.316 | 0.241 | 0.030 | 0.336 | 0.098 | 1.31 | 10.71 | 0.94 | 3.21 | 0.09 | 0.12 | 0.09 | 0.30 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.293 | 0.136 | 1.25 | 2.72 | 1.00 | 2.15 | 0.37 | 0.46 | 0.37 | 0.79 |
| json | 0.301 | 0.269 | 0.185 | 0.267 | 0.221 | 1.12 | 1.63 | 1.13 | 1.36 | 0.61 | 0.69 | 0.69 | 0.84 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.313 | 0.105 | 1.69 | 9.05 | 0.99 | 2.96 | 0.11 | 0.19 | 0.11 | 0.33 |
| nbody | 0.304 | 0.183 | 0.025 | 0.287 | 0.121 | 1.66 | 12.34 | 1.06 | 2.51 | 0.08 | 0.13 | 0.09 | 0.20 |
| richards | 0.314 | 0.218 | 0.045 | 0.309~ | 0.136 | 1.44 | 7.06 | 1.02 | 2.31 | 0.14 | 0.20 | 0.14 | 0.33 |
| sieve | 0.301 | 0.280 | 0.103 | 0.297 | 0.176 | 1.07 | 2.92 | 1.01 | 1.72 | 0.34 | 0.37 | 0.35 | 0.59 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.458 | 0.143 | 1.32 | 24.79 | 0.97 | 3.10 | 0.04 | 0.05 | 0.04 | 0.13 |
| strings | 0.296 | 0.201 | 0.121 | 0.269 | 0.215 | 1.47 | 2.44 | 1.10 | 1.37 | 0.41 | 0.60 | 0.45 | 0.56 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.05** | **2.24** | **0.20** | **0.28** | **0.21** | **0.46** |

Versus M3, qlua-jit: nbody 1.62x faster (0.196 s to 0.121 s), mandelbrot 1.25x, json 1.14x, strings 1.15x, fannkuch 1.05x; fib, heapsort, richards, sieve, spectralnorm and closures within 3%; binarytrees 0.94x (0.159 s to 0.169 s, not explained yet; LuaJIT's own cell varies by 8%).

What changed:

- Emitter: `ljitgen.lua` now re-lays out every stencil at build time (it calls `objdump -d` for instruction boundaries). A branch that landed on a local `jmp HOLE` goes straight to the hole, the hot trace falls through into the next stencil, and slow blocks (calls, exits) move to a cold part placed after the function's hot code. Arithmetic stencils got a straight float x float path.
- Calls: one-argument calls to `math.sqrt`, `math.floor` and `math.abs` are computed inline, guarded on the identity of the C function; anything else takes the normal call.
- Tables: a per-site cached node position for constant string keys (GETFIELD, SETFIELD, SELF, GETTABUP), and an inline `#t`.
- Runtime: `table.concat` reads the array part directly; the pattern matcher skips start positions that cannot match.

Gate: `testes-jit/gate.sh --full` ALL PASS (release, ltests, asan, hardstack; JIT off, threshold 0, exit stress), 108 differential cases, 200 fuzz seeds, upstream suite `final OK` with JIT off, threshold 0 and exit stress.

Notes:

- A first run of this benchmark, taken while another agent's test suite was running, showed sieve 30% slower with the JIT on and off. Three direct reruns and a second full run did not reproduce it, so the table above is the second run.
- The interpreter with the JIT off is 1.05x stock on geomean; fib is still 0.94x and spectralnorm 0.97x.
- No benchmark beats LuaJIT yet. Closest: closures 0.94x, binarytrees 0.91x, json 0.84x, heapsort 0.79x.
- Not done in this round: the fast call entry (fib), frameless table fast paths, float-first compare stencils, integer-only FORLOOP variants, the lstrlib argument-checking overhead.

### M6 — performance round 3: first wins over LuaJIT (2026-12-20)

Five parallel tracks plus one interpreter fix, merged without conflicts. Source: `bench/results/m6-perf-round3.md` (run took 16 s; stock and LuaJIT columns reused from `m0-baseline`).

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.256 | 0.142 | 1.64 | 2.53 | 1.52 | 2.73 | 0.39 | 0.65 | 0.60 | 1.08 |
| closures | 0.301 | 0.198 | 0.125 | 0.277 | 0.116~ | 1.52 | 2.42 | 1.09 | 2.59 | 0.41 | 0.63 | 0.45 | 1.07 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.294 | 0.103 | 1.23 | 4.56 | 1.01 | 2.90 | 0.22 | 0.27 | 0.22 | 0.63 |
| fib | 0.316 | 0.241 | 0.030 | 0.333 | 0.097 | 1.31 | 10.71 | 0.95 | 3.25 | 0.09 | 0.12 | 0.09 | 0.30 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.287 | 0.134 | 1.25 | 2.72 | 1.02 | 2.19 | 0.37 | 0.46 | 0.37 | 0.80 |
| json | 0.301 | 0.269 | 0.185 | 0.225 | 0.175 | 1.12 | 1.63 | 1.34 | 1.72 | 0.61 | 0.69 | 0.82 | 1.06 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.276 | 0.099 | 1.69 | 9.05 | 1.12 | 3.12 | 0.11 | 0.19 | 0.12 | 0.34 |
| nbody | 0.304 | 0.183 | 0.025 | 0.291 | 0.117 | 1.66 | 12.34 | 1.05 | 2.60 | 0.08 | 0.13 | 0.08 | 0.21 |
| richards | 0.314 | 0.218 | 0.045 | 0.311 | 0.125 | 1.44 | 7.06 | 1.01 | 2.52 | 0.14 | 0.20 | 0.14 | 0.36 |
| sieve | 0.301 | 0.280 | 0.103 | 0.297 | 0.164 | 1.07 | 2.92 | 1.02 | 1.84 | 0.34 | 0.37 | 0.35 | 0.63 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.445 | 0.134 | 1.32 | 24.79 | 1.00 | 3.31 | 0.04 | 0.05 | 0.04 | 0.13 |
| strings | 0.296 | 0.201 | 0.121 | 0.184 | 0.139 | 1.47 | 2.44 | 1.61 | 2.13 | 0.41 | 0.60 | 0.66 | 0.88 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.13** | **2.52** | **0.20** | **0.28** | **0.23** | **0.52** |

qlua-jit now beats LuaJIT (JIT on) on three benchmarks: binarytrees 1.08x, closures 1.07x, json 1.06x. Next closest: strings 0.88x, heapsort 0.80x. These margins are at the edge of the LuaJIT cells' noise (up to 8% on binarytrees), so treat them as "level or slightly ahead".

Versus M5, qlua-jit: strings 1.55x faster (0.215 s to 0.139 s), json 1.26x, binarytrees 1.19x, closures 1.15x, fannkuch 1.12x, richards 1.09x, sieve 1.07x, spectralnorm 1.07x, mandelbrot 1.06x; fib, heapsort and nbody within 3%.

What changed:

- Strings runtime: the hottest `string.*` functions read their arguments directly from the stack instead of through the checking API; the 256 one-character strings are pre-interned; the pattern matcher hoists the class decode out of its repeat loops and has an anchored fast path for a single set with `*`.
- Allocation: a fast path in `luaH_resize` for fresh tables, and a direct pool pop/push when the default allocator is installed. binarytrees: 888M to 764M cycles.
- Calls: a compiled call that passes enough arguments enters the callee past its prologue; `VARARGPREP` and `VARARG` are inline for the common case.
- Tables: array reads and writes with integer keys are frameless (slow paths moved into tail-called helpers); `t[k]` with a run-time string key probes the node inline.
- Stencil variants: a static type guess per operand picks int-first or float-first straight-line variants of arithmetic and compare stencils. The guess only chooses the layout; every variant still checks the tags.
- Interpreter: `luaV_execute` is compiled with GCC's cross-jumping and GCSE off, which restores one dispatch jump per opcode (80 instead of 3).

Gate: `testes-jit/gate.sh --full` ALL PASS (release, ltests, asan, hardstack; JIT off, threshold 0, exit stress), 113 differential cases, 200 fuzz seeds, upstream suite `final OK` with JIT off, threshold 0 and exit stress.

Notes:

- The interpreter with the JIT off is 1.13x stock on geomean (strings 1.61x, binarytrees 1.52x, json 1.34x, mandelbrot 1.12x); fib is still 0.95x.
- mandelbrot's tier-1 inner loop is bound by store-to-load forwarding through the Lua stack (about 27 cycles per iteration), not by instruction count. Only register-held values fix that; the specializing tier (0.045 s on its branch) is being merged next.
- The header dependencies of the JIT objects are incomplete in the makefile: after a change to `lstate.h` or `lobject.h`, run `make clean` first.

### M7 — specializing tier merged (2026-12-20)

Tier 2 keeps unboxed integers and floats in machine registers across innermost numeric loops. Source: `bench/results/m7-tier2.md` (run took 15 s).

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.255 | 0.141 | 1.64 | 2.53 | 1.52 | 2.75 | 0.39 | 0.65 | 0.60 | 1.09 |
| closures | 0.301 | 0.198 | 0.125 | 0.276 | 0.116 | 1.52 | 2.42 | 1.09 | 2.60 | 0.41 | 0.63 | 0.45 | 1.08 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.294 | 0.093 | 1.23 | 4.56 | 1.01 | 3.22 | 0.22 | 0.27 | 0.22 | 0.71 |
| fib | 0.316 | 0.241 | 0.030 | 0.333 | 0.097 | 1.31 | 10.71 | 0.95 | 3.27 | 0.09 | 0.12 | 0.09 | 0.31 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.286 | 0.137 | 1.25 | 2.72 | 1.02 | 2.14 | 0.37 | 0.46 | 0.37 | 0.78 |
| json | 0.301 | 0.269 | 0.185 | 0.225 | 0.176 | 1.12 | 1.63 | 1.33 | 1.71 | 0.61 | 0.69 | 0.82 | 1.05 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.277 | 0.043 | 1.69 | 9.05 | 1.12 | 7.14 | 0.11 | 0.19 | 0.12 | 0.79 |
| nbody | 0.304 | 0.183 | 0.025 | 0.285 | 0.117 | 1.66 | 12.34 | 1.07 | 2.59 | 0.08 | 0.13 | 0.09 | 0.21 |
| richards | 0.314 | 0.218 | 0.045 | 0.302 | 0.120 | 1.44 | 7.06 | 1.04 | 2.63 | 0.14 | 0.20 | 0.15 | 0.37 |
| sieve | 0.301 | 0.280 | 0.103 | 0.295 | 0.155 | 1.07 | 2.92 | 1.02 | 1.94 | 0.34 | 0.37 | 0.35 | 0.66 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.443 | 0.137 | 1.32 | 24.79 | 1.00 | 3.23 | 0.04 | 0.05 | 0.04 | 0.13 |
| strings | 0.296 | 0.201 | 0.121 | 0.183 | 0.139 | 1.47 | 2.44 | 1.61 | 2.12 | 0.41 | 0.60 | 0.66 | 0.87 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.13** | **2.74** | **0.20** | **0.28** | **0.23** | **0.56** |

Versus M6, qlua-jit: mandelbrot 2.3x faster (0.099 s to 0.043 s; LuaJIT 0.034 s), fannkuch 1.11x, sieve 1.06x; everything else unchanged.

How it works:

- Still copy-and-patch: about 2,150 register-variant stencils generated by macros (`ljit_s_t2.c`), named by the registers their operands live in. Integers use r15, rdi, rsi, rbx, rbp; floats use xmm0-xmm6. The build's generator step takes 0.6 s for all of them.
- A loop is compiled on its first back-edge, from the types seen in the live frame. Entry guards check those types once. A failed guard inside the loop writes the cached registers back to their slots and continues in the tier-1 code of the same function at the same pc.
- Covered: arithmetic, bitwise ops, compares fused with their jump, integer and float `for` loops, `while` loops, array reads and writes with integer keys, upvalue reads.
- Not covered yet, so the loop stays in tier 1: any call, field access (`GETFIELD`/`SETFIELD`), more than 5 integer or 7 float values, loops closed by a compare (`repeat ... until`). This is why nbody (fields, `math.sqrt`), spectralnorm (a call per element) and heapsort (7 integers in the sift loop) did not move.

Correctness:

- An adversarial pass found one wrong-answer bug: `if x then` inside a region trusted an assumed type that had no entry guard, so a later call with `x = nil` took the wrong branch. Fixed with a guard and a regression case. A fuzzer aimed at tier-2 loops (`testes-jit/fuzz.sh --gen t2`) found it in about 0.5% of seeds before the fix; 2,000 seeds pass now.
- A second bug (a stale local visible only to a hook installed from a signal handler while the loop runs) was fixed by review. It has no automated test.
- Gate: `testes-jit/gate.sh --full` ALL PASS, 119 differential cases, upstream suite `final OK` with JIT off, threshold 0, exit stress and `LUA_JIT_T2=0`.

Notes:

- The `lua` binary grew from 531 KB to 1.16 MB with the tier-2 stencil tables.
- Largest remaining gaps to LuaJIT: spectralnorm 0.13x, nbody 0.21x, fib 0.31x, richards 0.37x.

### M9 — performance round 4 (2026-12-20)

Five parallel tracks, merged cleanly except one static-name clash in the new amalgamated build (fixed by a rename). Source: `bench/results/m9-perf-round4.md` (run took 16 s, on a machine busy with two tier-2 agents; cells marked `~` were noisy).

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.258 | 0.134 | 1.64 | 2.53 | 1.51 | 2.91 | 0.39 | 0.65 | 0.59 | 1.15 |
| closures | 0.301 | 0.198 | 0.125 | 0.277 | 0.110 | 1.52 | 2.42 | 1.09 | 2.73 | 0.41 | 0.63 | 0.45 | 1.13 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.297 | 0.092 | 1.23 | 4.56 | 1.01 | 3.24 | 0.22 | 0.27 | 0.22 | 0.71 |
| fib | 0.316 | 0.241 | 0.030 | 0.335 | 0.085 | 1.31 | 10.71 | 0.94 | 3.71 | 0.09 | 0.12 | 0.09 | 0.35 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.287 | 0.126 | 1.25 | 2.72 | 1.02 | 2.32 | 0.37 | 0.46 | 0.37 | 0.85 |
| json | 0.301 | 0.269 | 0.185 | 0.208~ | 0.153 | 1.12 | 1.63 | 1.45 | 1.96 | 0.61 | 0.69 | 0.89 | 1.21 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.324 | 0.046 | 1.69 | 9.05 | 0.96 | 6.67 | 0.11 | 0.19 | 0.11 | 0.74 |
| nbody | 0.304 | 0.183 | 0.025 | 0.304 | 0.104 | 1.66 | 12.34 | 1.00 | 2.91 | 0.08 | 0.13 | 0.08 | 0.24 |
| richards | 0.314 | 0.218 | 0.045 | 0.306~ | 0.096 | 1.44 | 7.06 | 1.03 | 3.28 | 0.14 | 0.20 | 0.15 | 0.46 |
| sieve | 0.301 | 0.280 | 0.103 | 0.291 | 0.150 | 1.07 | 2.92 | 1.03 | 2.01 | 0.34 | 0.37 | 0.35 | 0.69 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.450~ | 0.138~ | 1.32 | 24.79 | 0.98 | 3.20 | 0.04 | 0.05 | 0.04 | 0.13 |
| strings | 0.296 | 0.201 | 0.121 | 0.238~ | 0.135~ | 1.47 | 2.44 | 1.24 | 2.19 | 0.41 | 0.60 | 0.51 | 0.90 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.09** | **2.92** | **0.20** | **0.28** | **0.22** | **0.60** |

Versus M7, qlua-jit: richards 1.25x faster (0.120 s to 0.096 s), json 1.15x, fib 1.14x, nbody 1.13x, heapsort 1.09x, binarytrees 1.05x, closures 1.05x, strings 1.03x, sieve 1.03x; fannkuch, spectralnorm and mandelbrot unchanged. The three wins over LuaJIT widened: json 1.21x, binarytrees 1.15x, closures 1.13x.

What changed:

- Build: the default `lua` and `liblua.a` are now built from the amalgamation (`onelua.c`, JIT runtime included; stencil objects stay separate). `make SEPARATE=1` gives the old per-file build. Header dependencies are generated (`-MMD`), so the stale-object problem is gone. `make pgo` is an optional profile-guided build (38 s; measured -2.6% cycles on the JIT engine, -14% on json); the default build does not depend on it.
- Calls: a call to the function being compiled itself is recognized by closure identity and jumps directly to its own first instruction, skipping every per-callee load. `string.byte(s, i)` is computed inline.
- Tables: a simpler per-site cache encoding (byte offset plus table size) shortens every cached field access; the stencil relayout now also splits stencils that tail-call helpers. richards: 671M to 576M cycles from this alone.
- Type hints: stencil variants are now chosen from the types seen in the live frame when a function is compiled, not only from constants. Hints choose layout only; every variant still checks tags.
- Runtime: `gsub` with a character-set pattern uses a table built once per call; integer-to-string conversion avoids `snprintf`; sequential array fills grow the array part without a rehash per doubling.

Notes:

- The amalgamated build moved the interpreter (JIT off) by code layout alone: mandelbrot is 16% slower and nbody 5% slower in cycles than with the per-file build, json 6% faster; instruction counts are the same. `make pgo` removes the mandelbrot loss. The interpreter geomean in this table (1.09x stock) is lower than M7's 1.13x for that reason.
- fib is now about 78 instructions per call and bound by instruction throughput (IPC about 4.9, 1.6% of time in mispredicts). The remaining cost is the `CallInfo` protocol itself; going further needs frames that are materialized lazily.
- Warm-up was measured and is not a lever: thresholds from 4 to 256 are within 2% on every benchmark except strings.

### M8 — tier 2, second version (2026-12-20, merged after M9)

Source: `bench/results/m8-tier2-v2.md`. The run was taken while five other agents were building and testing, so half the cells are marked noisy; the geomean is the reliable figure.

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.250 | 0.135~ | 1.64 | 2.53 | 1.55 | 2.87 | 0.39 | 0.65 | 0.61 | 1.13 |
| closures | 0.301 | 0.198 | 0.125 | 0.279 | 0.115~ | 1.52 | 2.42 | 1.08 | 2.61 | 0.41 | 0.63 | 0.45 | 1.08 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.327~ | 0.102 | 1.23 | 4.56 | 0.91 | 2.92 | 0.22 | 0.27 | 0.20 | 0.64 |
| fib | 0.316 | 0.241 | 0.030 | 0.347 | 0.092~ | 1.31 | 10.71 | 0.91 | 3.45 | 0.09 | 0.12 | 0.09 | 0.32 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.293~ | 0.132~ | 1.25 | 2.72 | 1.00 | 2.21 | 0.37 | 0.46 | 0.37 | 0.81 |
| json | 0.301 | 0.269 | 0.185 | 0.210 | 0.151~ | 1.12 | 1.63 | 1.44 | 2.00 | 0.61 | 0.69 | 0.88 | 1.23 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.334~ | 0.043 | 1.69 | 9.05 | 0.93 | 7.18 | 0.11 | 0.19 | 0.10 | 0.79 |
| nbody | 0.304 | 0.183 | 0.025 | 0.326 | 0.106 | 1.66 | 12.34 | 0.93 | 2.88 | 0.08 | 0.13 | 0.08 | 0.23 |
| richards | 0.314 | 0.218 | 0.045 | 0.309 | 0.096 | 1.44 | 7.06 | 1.02 | 3.28 | 0.14 | 0.20 | 0.14 | 0.46 |
| sieve | 0.301 | 0.280 | 0.103 | 0.305 | 0.164 | 1.07 | 2.92 | 0.99 | 1.83 | 0.34 | 0.37 | 0.34 | 0.63 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.465 | 0.052 | 1.32 | 24.79 | 0.95 | 8.43 | 0.04 | 0.05 | 0.04 | 0.34 |
| strings | 0.296 | 0.201 | 0.121 | 0.173 | 0.116 | 1.47 | 2.44 | 1.71 | 2.54 | 0.41 | 0.60 | 0.70 | 1.04 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.09** | **3.13** | **0.20** | **0.28** | **0.22** | **0.64** |

spectralnorm went from 0.138 s to 0.052 s (LuaJIT 0.018 s). strings is level with LuaJIT (1.04x, within noise). Geomean versus LuaJIT: 0.60x to 0.64x.

What changed in tier 2:

- Small Lua leaf functions are inlined into a region: straight-line bodies of arithmetic on their parameters, no upvalues, at most 64 instructions. The call site guards the callee's identity; no `CallInfo` is pushed. This is what moved spectralnorm (`A(i, j)` in the inner loops).
- An instruction tier 2 cannot specialize no longer rejects the loop. The region writes its registers back, runs the instruction's tier-1 stencil, and reloads through type guards. Calls, field access, `#`, `..`, closures and upvalue writes are handled this way. It makes more loops compile (heapsort: 7 of 8, was 2 of 8) but is not a speedup by itself: each such instruction costs a full write-back and reload.
- A slot whose type differs between paths is kept in memory at the merge instead of rejecting the loop. A loop rejected on its first back-edge is retried later with a growing cool-down (spectralnorm's first call sees integers where later calls see floats).

Correctness, from the merge-and-break pass:

- Wrong answer, fixed: an inlined callee was identified by its `Proto` address. A call-out inside the running region could collect that function and load a new one at the same address, and the old inlined body kept running. The guard now also checks that the region is still valid. Regression case `t2_merge.lua` ("aba").
- Fixed by review, no failing test: a hook installed by a call-out mid-iteration was not seen by a later inlined call in the same iteration.
- Found at merge time: tier 2 values the holes of tier-1 stencils with its own copy of the hole evaluator, which did not know a hole added in round 4 (`UVB`). It failed safe (the region was rejected). The copy should be replaced by a shared function.
- 5,000 tier-2 fuzz seeds, 129 differential cases, the full gate and the upstream suite pass.

Still not covered: nbody's inner loop needs about 13 float values against 7 registers and is rejected ("too many floats"); heapsort's sift loop needs 7 integers against 5. Field access inside regions is still a call-out. Loop nests are not regions yet.

### M10 — performance round 5 (2026-12-20)

Five parallel tracks, merged without conflicts. Source: `bench/results/m10-perf-round5.md` (run took 14 s).

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.262 | 0.127 | 1.64 | 2.53 | 1.49 | 3.06 | 0.39 | 0.65 | 0.59 | 1.21 |
| closures | 0.301 | 0.198 | 0.125 | 0.278 | 0.112 | 1.52 | 2.42 | 1.08 | 2.68 | 0.41 | 0.63 | 0.45 | 1.11 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.301 | 0.091 | 1.23 | 4.56 | 0.99 | 3.27 | 0.22 | 0.27 | 0.22 | 0.72 |
| fib | 0.316 | 0.241 | 0.030 | 0.336 | 0.086 | 1.31 | 10.71 | 0.94 | 3.69 | 0.09 | 0.12 | 0.09 | 0.34 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.282 | 0.122 | 1.25 | 2.72 | 1.04 | 2.39 | 0.37 | 0.46 | 0.38 | 0.88 |
| json | 0.301 | 0.269 | 0.185 | 0.199 | 0.138 | 1.12 | 1.63 | 1.52 | 2.18 | 0.61 | 0.69 | 0.93 | 1.34 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.280 | 0.043 | 1.69 | 9.05 | 1.11 | 7.23 | 0.11 | 0.19 | 0.12 | 0.80 |
| nbody | 0.304 | 0.183 | 0.025 | 0.278 | 0.106 | 1.66 | 12.34 | 1.09 | 2.87 | 0.08 | 0.13 | 0.09 | 0.23 |
| richards | 0.314 | 0.218 | 0.045 | 0.325 | 0.090~ | 1.44 | 7.06 | 0.97 | 3.50 | 0.14 | 0.20 | 0.14 | 0.50 |
| sieve | 0.301 | 0.280 | 0.103 | 0.275 | 0.138 | 1.07 | 2.92 | 1.09 | 2.19 | 0.34 | 0.37 | 0.37 | 0.75 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.448 | 0.052 | 1.32 | 24.79 | 0.99 | 8.44 | 0.04 | 0.05 | 0.04 | 0.34 |
| strings | 0.296 | 0.201 | 0.121 | 0.161 | 0.099 | 1.47 | 2.44 | 1.83 | 2.98 | 0.41 | 0.60 | 0.75 | 1.22 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.15** | **3.36** | **0.20** | **0.28** | **0.24** | **0.69** |

qlua-jit is ahead of LuaJIT on four benchmarks: json 1.34x, strings 1.22x, binarytrees 1.21x, closures 1.11x. Geomean versus LuaJIT: 0.64x to 0.69x. Versus M8: strings 1.17x faster, sieve 1.19x, json 1.09x, heapsort 1.08x, richards 1.07x, binarytrees 1.06x.

What changed:

- Binary size: `lua` went from 1.21 MB to 636 KB and `liblua.a` from 1.30 MB to 786 KB. The generated stencil tables are packed (8-byte relocation records, shared byte sequences and relocation lists between the repetitive tier-2 variants, names in one blob).
- Build: the default is now a hybrid. `lvm.c` is its own translation unit and everything else is amalgamated. Measured against the full amalgam with the JIT off: nbody 12% fewer cycles, mandelbrot 6%, no benchmark worse. `make pgo` now trains on the benchmarks plus the test suites.
- Emitter: loop heads are aligned; heapsort, fannkuch and closures gain 1-2% in cycles.
- Calls: a call right after `SELF` skips the math-intrinsic test; `string.char(c)` for one byte is computed inline from the pre-interned one-character strings; tail calls with 1 to 4 fixed arguments are native.
- Tables: reading an integer key that is absent from a table with no hash part and no metatable returns nil inline (binarytrees: 736M to 670M cycles); the class-lookup path in `SELF` does fewer loads.
- Runtime: short-string interning compares inline instead of calling `memcmp`; several `string.*` functions avoid locale lookups per character while keeping locale behavior (new test under a non-C locale).
- Standalone interpreter only (`lua.c`, glibc only): `mallopt(M_TOP_PAD, 32 MB)` at startup. Without it glibc returns the heap to the system each time a large array is dropped, and the next round pays a page fault per page. Page faults: sieve 26k to 0.3k, strings 6.6k to 0.4k. This is a process-wide malloc policy, so it is set by the application and not by the library; `-DLUA_NOMALLOPT` turns it off. It makes the process keep up to 32 MB of freed memory mapped.

Notes:

- The interpreter with the JIT off is back to 1.15x stock on geomean (strings 1.83x, json 1.52x, binarytrees 1.49x); fib is 0.94x and richards 0.97x.
- A per-site callee cache for non-self Lua calls was analysed and not built: a sound version needs as many loads as it removes.
- richards is now dominated by table stencils: `GETFIELD` 31%, `SELF` 20%, `SETFIELD` 8% of samples.

### M11 — tier 2, third version (2026-12-20)

Source: `bench/results/m11-tier2-v3.md` (min of 5 runs; taken with six other agents working, load average about 12).

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.251 | 0.119 | 1.64 | 2.53 | 1.55 | 3.26 | 0.39 | 0.65 | 0.61 | 1.29 |
| closures | 0.301 | 0.198 | 0.125 | 0.268 | 0.109 | 1.52 | 2.42 | 1.12 | 2.77 | 0.41 | 0.63 | 0.47 | 1.15 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.295 | 0.093 | 1.23 | 4.56 | 1.01 | 3.21 | 0.22 | 0.27 | 0.22 | 0.70 |
| fib | 0.316 | 0.241 | 0.030 | 0.335 | 0.085 | 1.31 | 10.71 | 0.94 | 3.72 | 0.09 | 0.12 | 0.09 | 0.35 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.283 | 0.117 | 1.25 | 2.72 | 1.03 | 2.49 | 0.37 | 0.46 | 0.38 | 0.91 |
| json | 0.301 | 0.269 | 0.185 | 0.199 | 0.141 | 1.12 | 1.63 | 1.52 | 2.13 | 0.61 | 0.69 | 0.93 | 1.31 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.277 | 0.043 | 1.69 | 9.05 | 1.12 | 7.15 | 0.11 | 0.19 | 0.12 | 0.79 |
| nbody | 0.304 | 0.183 | 0.025 | 0.276 | 0.067 | 1.66 | 12.34 | 1.10 | 4.55 | 0.08 | 0.13 | 0.09 | 0.37 |
| richards | 0.314 | 0.218 | 0.045 | 0.304 | 0.090 | 1.44 | 7.06 | 1.03 | 3.50 | 0.14 | 0.20 | 0.15 | 0.50 |
| sieve | 0.301 | 0.280 | 0.103 | 0.272 | 0.130 | 1.07 | 2.92 | 1.11 | 2.32 | 0.34 | 0.37 | 0.38 | 0.79 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.444 | 0.042 | 1.32 | 24.79 | 1.00 | 10.45 | 0.04 | 0.05 | 0.04 | 0.42 |
| strings | 0.296 | 0.201 | 0.121 | 0.157 | 0.097 | 1.47 | 2.44 | 1.88 | 3.05 | 0.41 | 0.60 | 0.77 | 1.25 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.18** | **3.60** | **0.20** | **0.28** | **0.24** | **0.74** |

nbody went from 0.106 s to 0.067 s (LuaJIT 0.025 s) and spectralnorm from 0.052 s to 0.042 s (LuaJIT 0.018 s). Geomean versus LuaJIT: 0.69x to 0.74x.

What changed in tier 2:

- Spilling: when a loop has more values than registers, the most used get registers and the rest stay typed in their Lua slots, read directly as memory operands. One register per class becomes scratch. heapsort's sift loop (7 integers) and nbody's inner loop (13 floats) now compile.
- Loop nests: an integer `for` loop wholly inside a region is part of the region, and a region can be entered at its `FORPREP`, not only at a back-edge. nbody's `advance()` i/j nest is one region, entered once per call.
- Typed field access: `GETFIELD`/`SETFIELD`/`GETTABUP`/`SETTABUP` with constant keys load and store numbers on registers, sharing tier 1's per-site node cache. `math.sqrt`, `floor` and `abs` are computed register to register.
- A region whose instructions are more than two thirds write-back and reload overhead is rejected (it measured 33% slower on nbody before typed fields landed). A region disabled by repeated deopts is recompiled later with a growing cool-down.

Correctness, from the merge-and-break pass (all found before merging to `jit`):

- Fixed, predates this round: when an inlined call's argument came from a slot still in memory, the argument mover read the slot's type before the guard that loads it, and could pick the float register for a value the guard then loaded as an integer. The fuzzer found it (seed 13) as a rejected region; with a float register also live it would have stored a stale value.
- Fixed: spilled destinations in the new field and intrinsic lowering produced a missing-stencil rejection (a lost speedup, not a wrong answer).
- 8,000 tier-2 fuzz seeds (the generator now emits loop nests and wide loops), 139 differential cases, the full gate and the upstream suite pass.

Known cost, not fixed: a loop that tier 2 rejects for good still runs a probing back-edge stencil (about 9 extra instructions per iteration) and is retried. closures executes 5.5% more instructions with tier 2 on than off for this reason; json is about 3% slower in cycles. Cycle counts with tier 2 on versus off: mandelbrot 235M vs 555M, fannkuch 516M vs 544M, heapsort 654M vs 682M, json 798M vs 774M.

### M12 — correctness audit and native self-recursion (2026-12-20)

Source: `bench/results/m12-audit-rec.md` (min of 5 runs). A first run of this benchmark showed five benchmarks twice as slow on both engines; an immediate rerun did not, so it was a disturbance on the benchmark CPU and the rerun is recorded.

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.253 | 0.119 | 1.64 | 2.53 | 1.54 | 3.28 | 0.39 | 0.65 | 0.61 | 1.29 |
| closures | 0.301 | 0.198 | 0.125 | 0.268 | 0.108 | 1.52 | 2.42 | 1.12 | 2.79 | 0.41 | 0.63 | 0.46 | 1.16 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.294 | 0.093 | 1.23 | 4.56 | 1.01 | 3.22 | 0.22 | 0.27 | 0.22 | 0.71 |
| fib | 0.316 | 0.241 | 0.030 | 0.333 | 0.059 | 1.31 | 10.71 | 0.95 | 5.38 | 0.09 | 0.12 | 0.09 | 0.50 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.284~ | 0.117~ | 1.25 | 2.72 | 1.03 | 2.50 | 0.37 | 0.46 | 0.38 | 0.92 |
| json | 0.301 | 0.269 | 0.185 | 0.208~ | 0.140~ | 1.12 | 1.63 | 1.44 | 2.16 | 0.61 | 0.69 | 0.89 | 1.33 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.277 | 0.043 | 1.69 | 9.05 | 1.12 | 7.18 | 0.11 | 0.19 | 0.12 | 0.79 |
| nbody | 0.304 | 0.183 | 0.025 | 0.285 | 0.067 | 1.66 | 12.34 | 1.07 | 4.55 | 0.08 | 0.13 | 0.09 | 0.37 |
| richards | 0.314 | 0.218 | 0.045 | 0.315 | 0.089 | 1.44 | 7.06 | 1.00 | 3.53 | 0.14 | 0.20 | 0.14 | 0.50 |
| sieve | 0.301 | 0.280 | 0.103 | 0.279 | 0.135 | 1.07 | 2.92 | 1.08 | 2.24 | 0.34 | 0.37 | 0.37 | 0.77 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.442 | 0.042 | 1.32 | 24.79 | 1.00 | 10.46 | 0.04 | 0.05 | 0.04 | 0.42 |
| strings | 0.296 | 0.201 | 0.121 | 0.159 | 0.097 | 1.47 | 2.44 | 1.86 | 3.03 | 0.41 | 0.60 | 0.76 | 1.25 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.16** | **3.72** | **0.20** | **0.28** | **0.24** | **0.76** |

#### Audit

Five auditors, one per area, each compared this tree against the stock Lua 5.5.1 binary instead of against our own interpreter. That matters because the earlier differential tests ran one binary with the JIT on and off, so a bug in the changed runtime, which both modes share, was invisible to them. New tools: `testes-jit/stockdiff.sh` (all cases under stock and under `./lua` in four modes) and randomized generators for call shapes, table operations and the string library.

Bugs found and fixed:

- Memory safety, string runtime: `table.concat` measured the array, then allocated its buffer, which can run a GC step, which can run a finalizer that changes the table; the unchecked copy then read a non-string. Segfault in every mode, JIT off included. Now the array is re-scanned after the allocation.
- Memory safety, allocator pool: a realloc that shrank a large block into a pool size class, when the pool could not supply a block, returned the old malloc block as if it were a pool block; it was later pushed onto a pool free list. Now it returns NULL as the allocator contract allows.
- Wrong result, calls: the inline `VARARGPREP` left out the nil store for a named vararg parameter with no vararg table, so `debug.getlocal` could see a stale value there and the GC could mark a dead object.
- GC timing, strings: `string.char`, one-byte `string.sub` results and the `string.char` intrinsic skipped the GC check that `lua_pushlstring` does. A loop whose only allocation point was such a call never ran a GC step, so finalizers ran late.
- Out of memory in tier 2: an exit-table allocation failure was unchecked and could produce wrong code. Regions are now rejected on allocation failure.
- Test fix: one differential case printed a dead temporary register, whose value depends on GC timing.

Clean after review and fuzzing: the table stencils (per-site caches, class idiom, array paths), the call paths other than the two above (9,000 random call-shape programs against stock in four modes), the core emitter and driver.

Reported and NOT fixed:

- `-(0/0) + 0/0` prints `-nan` in our interpreter and `nan` in stock and in our compiled code. x86 returns the first operand's NaN, and GCC commutes the operands of `+` and `*` in our build of the interpreter loop. Only expressions with two NaNs of different sign are affected. The same expression can therefore print differently before and after it is compiled.
- An embedder that calls `lua_setallocf` with an unrelated malloc-based allocator after `luaL_newstate` will free pool blocks with `free()` and crash. With stock Lua that works, because its blocks are plain malloc blocks. This is inherent to putting the pool behind `luaL_newstate`.
- `collectgarbage("count")` starts about 10 KB higher than stock (the 256 pre-interned one-character strings), so GC steps fall at different points than in stock.

Not covered by the audit: a line-by-line review of `ljitgen.lua`'s relayout and of the tier-2 and recursion code; allocation-failure injection aimed at the new fast paths; hooks installed from signal handlers.

#### Native self-recursion

fib went from 0.085 s to 0.059 s (471M to 327M cycles; LuaJIT 0.030 s).

- A self-recursive function whose body is integer arithmetic, compares and calls to itself gets a second, specialized version (`ljit_s_rec.c`, `ljit_r_rec.c`). Arguments are unboxed, a self call is a real `call`/`ret` with a small native frame, and no `CallInfo` or Lua stack frame is written.
- When something must observe frames (a hook is set, or the native depth budget of 120 levels is used up) the runtime rebuilds every pending activation as an ordinary Lua frame, exactly as tier 1 would have left it, and continues in tier-1 code. Type guards are only at entry: an all-integer body cannot fail a guard inside.
- Runaway recursion ends in the same `stack overflow` error at the same depth as stock (499,995 levels, identical traceback).
- Tested with the depth budget forced to 1 and 3, which materializes frames at every depth: the upstream suite and all differential cases pass. `LUA_JIT_REC=0` disables it.
- Not exercised: a hook installed from a signal handler while native frames are live.

### M13 — tier 2, fourth round (2026-12-20)

Source: `bench/results/m13-tier2-v4.md` (min of 5 runs).

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.259 | 0.124 | 1.64 | 2.53 | 1.50 | 3.14 | 0.39 | 0.65 | 0.59 | 1.24 |
| closures | 0.301 | 0.198 | 0.125 | 0.270 | 0.105 | 1.52 | 2.42 | 1.11 | 2.87 | 0.41 | 0.63 | 0.46 | 1.19 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.295 | 0.092 | 1.23 | 4.56 | 1.01 | 3.24 | 0.22 | 0.27 | 0.22 | 0.71 |
| fib | 0.316 | 0.241 | 0.030 | 0.335 | 0.061 | 1.31 | 10.71 | 0.94 | 5.22 | 0.09 | 0.12 | 0.09 | 0.49 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.283 | 0.117 | 1.25 | 2.72 | 1.03 | 2.51 | 0.37 | 0.46 | 0.38 | 0.92 |
| json | 0.301 | 0.269 | 0.185 | 0.202 | 0.142 | 1.12 | 1.63 | 1.49 | 2.12 | 0.61 | 0.69 | 0.91 | 1.30 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.277 | 0.044 | 1.69 | 9.05 | 1.12 | 7.07 | 0.11 | 0.19 | 0.12 | 0.78 |
| nbody | 0.304 | 0.183 | 0.025 | 0.273 | 0.054 | 1.66 | 12.34 | 1.11 | 5.67 | 0.08 | 0.13 | 0.09 | 0.46 |
| richards | 0.314 | 0.218 | 0.045 | 0.313 | 0.087~ | 1.44 | 7.06 | 1.01 | 3.62 | 0.14 | 0.20 | 0.14 | 0.51 |
| sieve | 0.301 | 0.280 | 0.103 | 0.274 | 0.133 | 1.07 | 2.92 | 1.10 | 2.27 | 0.34 | 0.37 | 0.38 | 0.78 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.445 | 0.043 | 1.32 | 24.79 | 1.00 | 10.31 | 0.04 | 0.05 | 0.04 | 0.42 |
| strings | 0.296 | 0.201 | 0.121 | 0.160 | 0.096 | 1.47 | 2.44 | 1.84 | 3.06 | 0.41 | 0.60 | 0.76 | 1.26 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.16** | **3.78** | **0.20** | **0.28** | **0.24** | **0.77** |

nbody went from 0.067 s to 0.054 s (LuaJIT 0.025 s; 372M to 296M cycles). Geomean versus LuaJIT: 0.76x to 0.77x.

What changed in tier 2:

- Field access at a fixed node: within a straight-line span of code, once a slot is known to hold a table of a given node size with a given key at a given node, later accesses to fields of that slot are a load or store at a baked-in offset plus a tag check. The knowledge is dropped at any branch target, any call-out and any write to the slot; values are never cached, so stores through an alias are seen. nbody: 1,928M to 1,307M instructions.
- Loops that tier 2 gives up on now cost nothing. The loop's back-edge keeps its ordinary tier-1 stencil and only its jump target is pointed at a probe; when the loop is rejected for good the target is patched back. closures went from 3,294M instructions to 3,122M, equal to tier 2 off (3,121M).
- Rejections for structural reasons are never retried, and the retry cool-down doubles instead of quadrupling. A loop containing a call that is neither inlined nor an intrinsic is rejected up front: every such region measured slower than tier 1.

With tier 2 on versus off, in millions of cycles: nbody 295/584, spectralnorm 231/745, mandelbrot 238/555, sieve 710/825, fannkuch 509/544, heapsort 645/674; closures, json, fib, richards, binarytrees and strings are equal within 1%. No benchmark is slower with tier 2 on.

Correctness:

- The merge-and-break pass found no wrong answer but found the tests too weak to catch one: a mutant with the call-out barrier of the new field code removed passed all 10,000 fuzz seeds and the first version of the aliasing case. The aliasing case now prints every result of every run and fails on the mutant; the generator turns plain calls into metamethod call-outs in half the seeds so regions with call-outs are generated again.
- The planned hoisting of guards out of loops was not built. No fact about a table crosses a back-edge.
- 10,000 tier-2 fuzz seeds, 164 differential cases (all also identical to the stock binary in four modes), the full gate and the upstream suite pass.

Not done in this round: nests containing `while`/`repeat` loops or float `for` loops (fannkuch, sieve, heapsort); spectralnorm's outer loops, still rejected because loop controls and inlined values cannot be spilled; spill choice by loop depth.
