# qlua JIT report

Copy-and-patch JIT for Lua 5.5. This file describes the current state. The milestone-by-milestone log up to the cleanup (M0 to M14, including every bug found and every mechanism added and later removed) is in `bench/results/JIT_REPORT-history-2026-12-20.md`.

## Goal and rules

- Goal: geomean wall time at or better than LuaJIT 2.1 over a broad benchmark suite.
- No overfitting: an optimization must show gains across several unrelated programs. The rule applied at integration is about 3% on three or more programs of the studied suites, or about 1% geomean; otherwise the change is reverted.
- Stay close to upstream Lua: upstream files carry only small JIT hooks inside `#if defined(LUA_USE_JIT)` and one attribute on `luaV_execute`. New functionality lives in new files.
- Correctness before speed: results, error messages, tracebacks, debug API and hook behaviour must match stock Lua 5.5.1. Every guard needs a test that fails when the guard is removed.
- Copy-and-patch only: machine code comes from stencils compiled ahead of time by GCC. No third-party library at run time.
- Portability: amd64 today; arm64 and riscv64 backends once the architecture is settled.

## Where it stands

Geomean ratios, wall time. Above 1 means qlua is faster.

| state | date | interp vs stock | JIT vs stock | JIT vs LuaJIT: core | ext | validation | all 44 |
|:---|:---|---:|---:|---:|---:|---:|---:|
| before cleanup (M17) | 2026-12-20 | 1.18 | 2.42 | 0.77 | 0.55 | 0.66 | 0.64 |
| after cleanup (M18) | 2026-12-21 | 1.08 | 2.03 | 0.55 | 0.49 | 0.59 | 0.53 |
| round R1 | 2026-12-21 | 1.08 | 2.09 | 0.56 | 0.51 | 0.61 | 0.55 |
| round R2 | 2026-12-21 | 1.07 | 2.13 | 0.57 | 0.52 | 0.61 | 0.56 |
| round R3 | 2026-12-21 | 1.08 | 2.17 | 0.58 | 0.53 | 0.63 | 0.57 |

Reference points: LuaJIT is 3.81x stock over the 44 programs (core 4.96x, ext 3.84x, validation 2.88x); LuaJIT's interpreter alone is 1.42x stock.

The cleanup lowered the score on purpose. It removed mechanisms that helped one or two programs of the original twelve (a native-recursion tier that only fib used, leaf-call inlining that only spectralnorm used, typed field access in loops that only nbody used) and reverted runtime edits in upstream files whose gain was concentrated in two string benchmarks. See "What was removed" below.

## Benchmarks

Three suites, each program sized for about 0.3 s on stock Lua:

- `core` (`bench/*.lua`, 12 programs): the original suite. Several removed mechanisms had been built with these programs in mind.
- `ext` (`bench/held/*.lua`, 20 programs): written by authors who were not allowed to read the JIT or this report. Studied and profiled.
- `validation` (`bench/validation/*.lua`, 12 programs): written the same way, never profiled or tuned against. Run at milestones only, as an overfitting check.

Method: every run's output is checked against the other engines. `bench/run.sh` pins each benchmark to its own physical P-core and can run several in parallel. The development loop uses cycle counts with 4 jobs (about 20 s for both qlua engines over all 44 programs); milestone tables use wall time with 2 jobs. `bench/profile.sh` attributes each program's cycles to fixed categories, and `bench/ablate.sh` measures each mechanism on and off. Details and noise figures are in `bench/README.md`.

## What exists

- Tier 1: every bytecode compiles to a stencil; values stay boxed in the Lua stack. `ljitgen.lua` turns the GCC-compiled stencil objects into tables at build time and re-lays out each stencil (jump threading, hot path first, slow blocks in a cold part).
- General tier-1 mechanisms, with their measured gain when on (ablation over core / ext):
  - inline array access: +15.3% / +12.3% (19 programs)
  - per-site table node caches for constant string keys: +7.7% / +8.1% (12 programs)
  - class lookup (`SELF` through `__index` tables): +5.7% / +6.7% (10 programs)
  - builtins computed inline (`math.sqrt`, `math.floor`, `math.abs`, `string.byte`): +2.3% / +2.3% (9 programs)
  - `==` against a constant by constant type: +1.6% / +2.1% (4 programs)
  - inline varargs and the self-call path: about +0.9% each
- Tier 2, numeric-loop core only: innermost integer and float loops with unboxed values in registers, array access with integer keys, upvalue reads. Any loop containing a call or a field access is rejected, and a rejected loop costs nothing afterwards. Gain: +10.3% / +2.3% (mandelbrot, matmul, sieve, fannkuch).
- Interpreter: `luaV_execute` is compiled with GCC's cross-jumping and GCSE off, which keeps one dispatch jump per opcode. Worth about 9% with the JIT off.
- Sizes: about 7,900 lines of JIT source, 2,048 stencils, `lua` binary 555 KB.

## Difference from upstream Lua 5.5.1

`git diff --numstat febad3d2` over upstream files: +208 / -4 lines in 9 files (`lua.c` and `onelua.c` are byte-identical to upstream).

| file | lines | what |
|:---|---:|:---|
| `lvm.c` | +74 | JIT entry, return and back-edge hooks; the dispatch attribute |
| `makefile` | +83 / -4 | JIT probe, stencil rules, generator step, extra objects, allocator switch |
| `lfunc.c`, `lstate.c` | +10 each | create and free JIT data |
| `lmathlib.c`, `lstrlib.c` | +7, +5 | function identities for the inline builtins |
| `lstate.h`, `lobject.h` | +6, +5 | three fields |

With `LUA_USE_JIT` undefined, every upstream `.c` file preprocesses to the same tokens as upstream except the attribute. `make JIT=0` builds the plain interpreter.

## Correctness

One entry point: `testes-jit/check.sh` (quick, about 45 s) and `testes-jit/check.sh --full` (about 5 minutes under load).

- The upstream test suite in release, assert, sanitizer and stack-reallocation builds, each with the JIT off, with every function compiled, and with an exit to the interpreter after every instruction.
- 175 differential cases compared against the same binary with the JIT off and against the stock Lua binary in four modes.
- Fuzzers against the stock binary: general programs, numeric loops, call shapes, table operations, the string library.
- A stencil verifier that re-decodes every re-laid-out stencil and checks it against the object code GCC produced; a check of the final code of compiled functions.
- A test of hooks installed asynchronously, the way an interrupt handler does it.
- Mutation testing: an independent review built 66 mutants (one removed guard or changed condition each) across the tables, calls, builtins, varargs, arithmetic, compares, loops, tier 2, the driver and the generator. 59 were caught; the other 7 are equivalent or dead conditions. The review found no wrong-result bug in the JIT and two holes in the tests (asynchronous hooks, external strings), both now covered.

## What was removed in the cleanup, and what it cost

Measured by ablation on the 32 studied programs before removal:

| removed | gain it had: core / ext | programs it helped |
|:---|---:|:---|
| tier-2 leaf-call inlining | +11% / +0.2% | spectralnorm |
| tier-2 typed field access | +6.4% / +0.3% | nbody |
| tier-2 loop nests, math on registers, spilling, call-outs | below 1% on ext | nbody, heapsort |
| native-recursion tier | +3.5% / +0.2% | fib |
| fast call entry, fixed-arity tail calls, type-hint variants, loop alignment | none measurable | none |
| runtime fast paths in `lstrlib.c`, `ltablib.c`, `ltable.c`, `lstring.c`, `lobject.c`, `ldo.c` | about +4% | strings, json |
| home-grown pool allocator in `lmem.c`/`lauxlib.c` | moved out of upstream files | see below |

Two real bugs found by an earlier audit were in the reverted runtime code (a crash in a `table.concat` fast path and heap corruption in the pool allocator).

## Round R1 (2026-12-21)

Three tier-1 tracks plus the allocator. Each mechanism was measured on and off over core+ext and kept only if it met the breadth rule. Results: `bench/results/r1.md` (cycles), `r1-wall.md`, profile in `r1-profile.md`.

Kept:

- Method calls on strings (`s:sub(...)`, `s:byte(...)`): the lookup through the string metatable is cached per site and verified on every use. Gain on ext +2.6%: lcs +24%, csv +9%, lzw +7%, raytrace +3%.
- New string keys stored inline when the key's main position is free and no `__newindex` applies. Gain on ext +2.3%: raytrace +17%, listrec +9%, funcs +6%, eventsim +4%, havlak +5%.
- Allocator: the standalone interpreter now uses srpmalloc, the single-threaded rpmalloc fork from Nelua, vendored under `rpmalloc/` and linked into the `lua` executable only (`liblua.a` and `luaL_newstate` keep the stock allocator; `lua.c` and `onelua.c` are byte-identical to upstream). Six bugs were fixed in srpmalloc and it was tuned for Lua, each as its own commit; the full patch against the Nelua original is `rpmalloc/srpmalloc-changes.patch`. Speed equals the previous pool; peak memory is about 5-8% higher. `make RPMALLOC=0` builds without it.
- Test infrastructure: `testes-jit/mutate.sh` runs every registered mutation point (53 now) and fails if one survives; `fuzzgen_spec.lua` generates programs meant to break speculation.

Reverted at integration, with their numbers:

- Inline `==` for two different tables: only rbtree gained (+7%).
- Counting backward conditional jumps so that `repeat ... until` loops in a function entered once get compiled: minivm 1.62x faster, nothing else moved, and it needs 7 lines in `lvm.c`. This is a gap in when code gets compiled, not a benchmark-specific path, so it is listed under "Decisions for the owner".
- A shorter path for calls to C functions: about 30 of 240 instructions per call, +0.35% geomean, and coroutines 6.6% slower.

## Round R2 (2026-12-21)

Four tier-1 tracks; results in `bench/results/r2.md`, `r2-wall.md`, profile in `r2-profile.md`.

Kept:

- Returns hand the caller its frame base instead of the caller reloading it. Gain about +1.9% over core+ext: fib +13%, spectralnorm +16% (layout-sensitive), towers +8%, closures +5%, bounce +3%. The finding behind it: call-heavy code runs at 5-6 instructions per cycle with almost no branch misses, so removing instructions does nothing; the cost is chains of dependent loads.
- `string.sub` and `string.char` computed inline, guarded on the identity of the library function, with the GC check where the library has it. Gain core +2.0% / ext +3.0%: lcs +23%, lzw +19%, strings +15%, csv +13%, base64 +8%, json +4%. Two validation programs that were never looked at gained too (config +12%, tokenizer +9%).

Reverted at integration:

- Integer keys in the hash part inline: one program gained.
- Float-first arithmetic and compare layouts, division by constants: no program moved beyond noise. The arithmetic cost is the store and reload of boxed values, not branch layout.
- Leaner return stencils alone: two programs.

A bug caught at integration, before merging: the two kept mechanisms were each correct but broke each other. The new intrinsic stored the old kind of return address after the call track had changed what a return expects, so a compiled Lua function named `sub` called from an intrinsic site resumed its caller with the wrong base. It is fixed, with a case that fails on the unfixed binary. The quick check had not caught it; integration now reads each track's stencils against the others' protocol changes.

## Round R3 (2026-12-21)

Three tier-1 tracks; results in `bench/results/r3.md`, `r3-wall.md`, profile in `r3-profile.md`. Only one mechanism met the breadth rule.

Kept:

- `type(v)`, `select('#', ...)` and `select(n, ...)` computed inline, guarded on the library function's identity. Gain core +1.5% / ext +1.1%: closures +9%, funcs +7%, template +5%, raytrace +4%.

Reverted at integration:

- Self calls that skip the callee prologue: only fib gained (+4%).
- Fixed-arity tail calls: about 1% on a few programs.
- A shared out-of-line call routine: a net loss on five programs.
- `ipairs` iteration inline: two programs (havlak +7%, deltablue +6%).
- Inline `#t`, lean helpers for integer and string key insertion: below 1% together.

What the round established:

- Call-heavy programs spend 61-88% of their time retiring instructions, at about 50 micro-ops per call and return. The remaining serial dependency is the `CallInfo` pointer: a call loads `ci->next`, the return loads `ci->previous`, about 10 cycles per call and return against 14 measured on fib.
- Per-site table caches hit 99% of the time. Table misses are rehash, resize and GC work that must stay exactly what stock does.
- Code placement alone moves single programs by up to 8.5% between builds with identical hot code (spectralnorm, richards, fib), because the start of each compiled function shifts by 64 bytes. Several apparent gains and losses in the ablation runs were this. Round R4 aligns function starts.

## Tier S: built, correct, not merged (2026-12-21)

A second, specializing tier was built in new files over five stages and went through four independent gates. It is parked on branch `parked/tier-s` (commit 3fb1189b, about 2,300 lines of JIT code and 500 of tests) and is not in `jit`.

What it does: a second compiled body per hot function. Every value stays in its Lua stack slot. Compile-time facts about slot types and table layout let its stencils skip checks. A failed guard continues in tier-1 code at the same instruction with nothing to write back. A cost model decides which functions get a body.

Correctness: clean at every gate. 73 mutation points, none of the tier's own survived. 20,000+ fuzz seeds against stock in ten modes. Upstream suite in seven modes.

Speed at the last gate, same binary with the tier on and off, cycles:

- Core+ext geomean +1.05% in two sessions. bounce +18% and spectralnorm +4% are the only programs gaining 3% or more; without bounce the other 31 programs come to +0.4%.
- No program more than 2% slower in both sessions. The earlier losers (fannkuch, sieve, fib) were fixed by general means: code layout, a direct hand-off to tier 2, and an entry cost in the benefit model.
- Validation geomean 0.1-0.3% slower with the tier on in all three sessions.

Verdict under the breadth rule: fails. The gain rests on one program and the validation suite does not gain. Skipping type checks while values stay in memory is not where the time goes: the earlier rounds measured the same thing in tier 1 (latency of loads, not the number of checks).

What would change the verdict: facts that survive modulo, global access and `#` (planned, not built), and a lower fixed cost for functions that never pay back (triggers alone cost 0.3-0.7%).

## Independent review of rounds R1-R3 (2026-12-21)

Three reviewers who wrote none of the code attacked what rounds R1-R3 added, by area (calls and returns; inline library functions and string methods; table fast paths and the allocator). A finding needed a program whose output differs from stock. A fourth engineer reproduced each finding and fixed what was confirmed.

Confirmed and fixed, each with a case that fails on the old binary:

- The older inline builtins (`math.sqrt`, `math.floor`, `math.abs`, `string.byte`) skipped the stack-room check a real C call makes. In deep recursion `stack overflow` was raised two lines later and five levels deeper than in stock. They also skipped the `CallInfo` a real call allocates, so `collectgarbage("count")` was 64 bytes lower.
- Inline builtins did not leave the library function's pushed values in the dead stack slots above the call. `debug.getlocal` on `(temporary)` slots showed different values than stock.

Test gaps closed: mutation points and cases for the hook checks after a tail-called C function and after a `__close` handler, and for the stack and `CallInfo` guards of every inline builtin.

Attacked and held: adjusted and multiple results, tail calls, `__call`, C functions calling back into Lua, coroutines and yields across every boundary, error positions and tracebacks, hooks of every kind, stack reallocation, to-be-closed variables, and every argument class of the inline builtins against the library source.

Confirmed and not fixed:

- `sizeof(Proto)` is 16 bytes larger than stock and `global_State` 8 bytes larger (the JIT's fields), so `collectgarbage("count")` and GC pacing differ slightly from stock in every mode, including `LUA_JIT=0`. Removing this needs the fields moved out of the accounted objects, in upstream files.
- The allocator handed out by `lua_getallocf` in the `lua` executable is single-threaded. A C module that calls it from a second thread crashes; stock's `realloc`-based allocator would not. `make RPMALLOC=0` restores stock's allocator.

## Decisions for the owner

- `repeat ... until` loops (and other loops closed by a conditional jump) in a function that is entered once are never compiled. The fix was built and tested (branch `parked/r1-loop-eq-osr`) and reverted under the breadth rule because one program of 44 shows the problem. It costs 7 guarded lines in `lvm.c`.
- Tier S (branch `parked/tier-s`): correct by every test, +1% on the studied programs, flat to slightly negative on the validation suite, about 2,300 lines. Not merged under the breadth rule. Merge it, continue it, or drop it.
- The `lua` executable's allocator (srpmalloc) is single-threaded by design. Keep it as the default, add a lock (cost to be measured), or default to `RPMALLOC=0`.
- Memory accounting differs from stock by 16 bytes per function prototype. Accept it, or move the JIT's per-function fields out of `Proto` (more upstream lines).
- The string-library fast paths removed in the cleanup were worth about 4% geomean (strings, json). They can come back only as edits to `lstrlib.c` or as a second implementation of library semantics on the JIT side; both were judged against the rules so far.

## Open items

- Second tier: see "Tier S" above; parked on `parked/tier-s`.
- Loops closed by a conditional jump (`repeat ... until`) in a function entered once are never compiled.
- With the JIT off the interpreter needs more C stack than stock in deep C-boundary nesting; not yet re-measured after the build went back to per-file.
- Portability inventory done (stencil sources compile for arm64 and riscv64 with small shims; GCC 16 has no `preserve_none` on riscv64). Backends not started.

## Results, after the cleanup (2026-12-21)

Wall time, min of 3 runs. Source: `bench/results/m18-cleanup-wall.tsv`.

| core | stock (s) | LuaJIT (s) | qlua interp (s) | qlua JIT (s) | JIT vs stock | JIT vs LuaJIT |
|:---|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.395 | 0.154 | 0.266 | 0.145 | 2.73x | 1.06x |
| closures | 0.302 | 0.105 | 0.255 | 0.115 | 2.63x | 0.92x |
| fannkuch | 0.300 | 0.066 | 0.304 | 0.091 | 3.30x | 0.72x |
| fib | 0.316 | 0.029 | 0.290 | 0.086 | 3.69x | 0.33x |
| heapsort | 0.293 | 0.107 | 0.278 | 0.126 | 2.33x | 0.85x |
| json | 0.304 | 0.187 | 0.280 | 0.206 | 1.47x | 0.91x |
| mandelbrot | 0.309 | 0.034 | 0.293 | 0.043 | 7.17x | 0.80x |
| nbody | 0.298 | 0.025 | 0.292 | 0.107 | 2.79x | 0.23x |
| richards | 0.310 | 0.045 | 0.305 | 0.090 | 3.45x | 0.50x |
| sieve | 0.301 | 0.103 | 0.306 | 0.157 | 1.91x | 0.66x |
| spectralnorm | 0.443 | 0.018 | 0.452 | 0.135 | 3.28x | 0.13x |
| strings | 0.296 | 0.120 | 0.294 | 0.210 | 1.41x | 0.57x |

| ext | stock (s) | LuaJIT (s) | qlua interp (s) | qlua JIT (s) | JIT vs stock | JIT vs LuaJIT |
|:---|---:|---:|---:|---:|---:|---:|
| base64 | 0.322 | 0.133 | 0.293 | 0.226 | 1.42x | 0.59x |
| bigint | 0.324 | 0.078 | 0.335 | 0.144 | 2.25x | 0.54x |
| bounce | 0.329 | 0.020 | 0.323 | 0.112 | 2.93x | 0.18x |
| coroutines | 0.326 | 0.110 | 0.322 | 0.228 | 1.43x | 0.48x |
| csv | 0.332 | 0.170 | 0.303 | 0.280 | 1.19x | 0.61x |
| deltablue | 0.302 | 0.068 | 0.276 | 0.178 | 1.69x | 0.38x |
| eventsim | 0.324 | 0.147 | 0.303 | 0.176 | 1.84x | 0.84x |
| funcs | 0.342 | 0.064 | 0.254 | 0.202 | 1.69x | 0.32x |
| havlak | 0.349 | 0.145 | 0.296 | 0.247 | 1.41x | 0.59x |
| lcs | 0.340 | 0.067 | 0.318 | 0.215 | 1.58x | 0.31x |
| listrec | 0.339 | 0.089 | 0.301 | 0.132 | 2.56x | 0.67x |
| lzw | 0.335 | 0.203 | 0.315 | 0.278 | 1.21x | 0.73x |
| matmul | 0.329 | 0.031 | 0.310 | 0.074 | 4.47x | 0.42x |
| minivm | 0.370 | 0.075 | 0.341 | 0.168 | 2.20x | 0.45x |
| queens | 0.337 | 0.147 | 0.326 | 0.154 | 2.19x | 0.95x |
| raytrace | 0.327 | 0.028 | 0.278 | 0.191 | 1.71x | 0.14x |
| rbtree | 0.342 | 0.168 | 0.349 | 0.188 | 1.82x | 0.89x |
| template | 0.343 | 0.135 | 0.317 | 0.277 | 1.24x | 0.49x |
| towers | 0.353 | 0.031 | 0.335 | 0.081 | 4.34x | 0.39x |
| wordfreq | 0.323 | 0.203 | 0.316 | 0.249 | 1.30x | 0.81x |

| validation | stock (s) | LuaJIT (s) | qlua interp (s) | qlua JIT (s) | JIT vs stock | JIT vs LuaJIT |
|:---|---:|---:|---:|---:|---:|---:|
| config | 0.345 | 0.168 | 0.312 | 0.278 | 1.24x | 0.61x |
| exprparser | 0.330 | 0.267 | 0.275 | 0.200 | 1.65x | 1.34x |
| gamelogic | 0.333 | 0.125 | 0.318 | 0.149 | 2.23x | 0.84x |
| inventory | 0.326 | 0.174 | 0.322 | 0.251 | 1.30x | 0.69x |
| matrixlib | 0.327 | 0.008 | 0.325 | 0.186 | 1.75x | 0.04x |
| memoize | 0.347 | 0.173 | 0.313 | 0.251 | 1.38x | 0.69x |
| observer | 0.349 | 0.198 | 0.336 | 0.140 | 2.49x | 1.41x |
| pathfinding | 0.318 | 0.152 | 0.314 | 0.165 | 1.93x | 0.92x |
| queuesim | 0.346 | 0.126 | 0.317 | 0.209 | 1.65x | 0.60x |
| statemachine | 0.338 | 0.105 | 0.303 | 0.195 | 1.73x | 0.54x |
| textwrap | 0.317 | 0.155 | 0.302 | 0.222 | 1.43x | 0.70x |
| tokenizer | 0.348 | 0.073 | 0.296 | 0.159 | 2.19x | 0.46x |

