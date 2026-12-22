# qlua JIT report

Copy-and-patch JIT for Lua 5.5. This file describes the current state of branch `jit`. The milestone-by-milestone log up to the cleanup (M0 to M14, including every bug found and every mechanism added and later removed) is in `bench/results/JIT_REPORT-history-2026-12-20.md`.

## Summary (2026-12-22)

- The JIT is 2.94x stock Lua 5.5.1 and 0.77x LuaJIT 2.1 over 44 programs (geomean, wall time), up from 0.65x. The goal of 1.0x LuaJIT is not reached.
- The step came from a new tier 2, "total regions": it compiles loops, loop nests and function bodies with any opcode. Numeric programs take 27% fewer cycles (the known ones) and 10-15% fewer (programs nobody tuned for). Object and text programs do not gain.
- Correctness: `testes-jit/check.sh --full` passes all 19 steps, 286 of 286 mutation points are caught, and the upstream suite passes. An independent review found six bugs in the new tier before the merge; all are fixed. Long test runs wait for the final verification phase (list below).
- Upstream files carry +265 / -5 lines in 14 files.
- What limits the rest: non-numeric programs spend 52% of their cycles in C (strings, GC, allocation, tables) and 13% in calls and returns. That is the current study.

## Goal and rules

Set by the owner on 2026-12-21.

- Goal: match or beat LuaJIT's geomean on a broad benchmark set, with a method JIT: no tracing, no runtime assembler. Numeric code in general (programs like nbody, mandelbrot, matmul, bigint) being fast is a goal of its own.
- Priorities: correctness, then efficiency, then simplicity. Between two solutions that do about equally well, the simpler one wins.
- Copy-and-patch only: machine code comes from stencils compiled by GCC at build time. GCC 16 features are welcome; machine-specific code stays in backend files so that arm64 and riscv64 can follow.
- The JIT stays minimal: every mechanism earns its size, and those that stop paying are removed. General mechanisms are preferred; a win for one kind of program is taken only if it is simple. Very complex or fragile optimizations are out of scope.
- Lua's own sources stay close to upstream (tracked below). No new library dependencies.
- Behaviour matches stock Lua 5.5, including errors, hooks, the debug API and the garbage collector. Every guard has a test that fails when the guard is removed.
- Validation and sealed benchmarks are never read or tuned against. A change needs a gain on programs it was not tuned on.
- Short parallel checks, a prototype before a full build, one gate per batch, and the direction re-evaluated at each milestone with measurements, negative results included.

## Where it stands

Geomean ratios, wall time. Above 1 means qlua is faster.

| state | date | interp vs stock | JIT vs stock | JIT vs LuaJIT: core | ext | validation | all 44 |
|:---|:---|---:|---:|---:|---:|---:|---:|
| before cleanup (M17) | 2026-12-20 | 1.18 | 2.42 | 0.77 | 0.55 | 0.66 | 0.64 |
| after cleanup (M18) | 2026-12-21 | 1.08 | 2.03 | 0.55 | 0.49 | 0.59 | 0.53 |
| round R1 | 2026-12-21 | 1.08 | 2.09 | 0.56 | 0.51 | 0.61 | 0.55 |
| round R2 | 2026-12-21 | 1.07 | 2.13 | 0.57 | 0.52 | 0.61 | 0.56 |
| round R3 | 2026-12-21 | 1.08 | 2.17 | 0.58 | 0.53 | 0.63 | 0.57 |
| round R5, final | 2026-12-21 | 1.08 | 2.19 | 0.59 | 0.54 | 0.63 | 0.58 |
| register tier P1/P2a, math builtins, revived mechanisms | 2026-12-21 | 1.07 | 2.23 | 0.59 | 0.56 | 0.63 | 0.59 |
| library functions without a C frame, LTO, table building, inlining in loop regions | 2026-12-21 | 1.15 | 2.48 | 0.65 | 0.61 | 0.72 | 0.65 |
| total regions replace the loop compiler | 2026-12-22 | 1.13 | 2.75 | 0.82 | 0.67 | 0.73 | 0.72 |
| C runtime second round, removal pass | 2026-12-22 | 1.13 | 2.85 | 0.83 | 0.71 | 0.73 | 0.75 |
| array growth, table facts, items of a loop checked once, more inlining by GCC | 2026-12-22 | 1.13 | 2.94 | 0.85 | 0.74 | 0.75 | 0.77 |

Part of the step to 0.65 is the compiler's: the JIT build now uses `-O3 -flto` and stock is measured at its normal flags. Stock built with `-O3 -flto` takes about 4.4% fewer cycles.

Reference points: LuaJIT is 3.81x stock over the 44 programs (core 4.96x, ext 3.84x, validation 2.88x); LuaJIT's interpreter alone is 1.42x stock.

The cleanup lowered the score on purpose. It removed mechanisms that helped one or two programs of the original twelve (a native-recursion tier that only fib used, leaf-call inlining that only spectralnorm used, typed field access in loops that only nbody used) and reverted runtime edits in upstream files whose gain was concentrated in two string benchmarks. See "What was removed" below.

Programs at or above LuaJIT: binarytrees (1.43x), closures (1.34x), json (1.31x), heapsort (1.29x), queens (1.29x), wordfreq (1.05x), csv (1.03x), eventsim (1.02x), minivm (1.00x), exprparser (2.02x), observer (1.60x), pathfinding (1.10x), inventory (1.03x). LuaJIT's own time on exprparser varies from 0.26 to 0.45 s between runs, so that ratio is not reliable. Table: `bench/results/d22c-wall.md`.

## Why parity was not reached

(Written after round R6. "Evening of 2026-12-21" has the newer measurements.)

The distance is not spread evenly. On programs that are mostly tables, strings and library calls the JIT is at 0.6x to 1.4x of LuaJIT. On numeric code with objects it is at 0.04x to 0.25x (matrixlib, spectralnorm, raytrace, bounce, nbody), and those programs pull the geomean down. There LuaJIT keeps numbers unboxed in registers across a whole trace, inlines calls, and removes temporary allocations. Tier 1 stores every result to the Lua stack as a boxed value and builds a real frame for every call.

Six rounds measured where tier 1's time goes, and several plausible ideas turned out wrong:

- Removing instructions or branches does not pay. Call-heavy and arithmetic code already retires 5-6 instructions per cycle with almost no branch misses.
- Removing type checks while values stay in memory does not pay. Tier S did exactly that and gained about 1% (see "Tier S").
- The per-site table caches hit 99% of the time; the table misses are rehash, resize and GC work that must stay stock's.
- A call and return is about 50 micro-ops and near the floor for a real frame. Guessing the `CallInfo` address to shorten the load chain gained nothing even at a 100% hit rate.
- Passing one result in a register to the next instruction does pay where it applies: 3-10% on four arithmetic programs (round R5). Passing a value loaded from a table the same way gained nothing, and extending it to returns, stores and chains of arithmetic added 0.1% (round R6). One hop at a time is close to exhausted.

Together these say the remaining cost is structural: one-instruction stencils with the stack as the only state between them. What it takes to move the numeric and object-heavy programs:

1. Values in registers across a whole loop body or function, not across one instruction pair. Tier 2 does this today only for innermost numeric loops without calls or field access.
2. Field access and method calls inside those regions, with the table shape checked once per region instead of once per access.
3. Calls inside those regions without a frame (inlining of small callees), and allocation removal for objects that do not escape.

Items 2 and 3 existed before the cleanup as mechanisms each built for one benchmark, which is why they were removed. They need to come back in a general form, driven by the broad suites. That is weeks of work under the current correctness bar, not a night.

## Benchmarks

Five suites, each program sized for about 0.3 s on stock Lua:

- `core` (`bench/*.lua`, 12 programs): the original suite. Several removed mechanisms had been built with these programs in mind.
- `ext` (`bench/held/*.lua`, 20 programs): written by authors who were not allowed to read the JIT or this report. Studied and profiled.
- `validation` (`bench/validation/*.lua`, 12 programs): written the same way, never profiled or tuned against. Run at milestones only, as an overfitting check.
- `fresh` (`bench/fresh/*.lua`, 10 programs, 5 numeric): written on 2026-12-21 by an author who had not seen the JIT's code or results. Studied and profiled since.
- `sealed` (`bench/sealed/*.lua`, 10 programs, 5 numeric): the other half of the same set. Never read or profiled; timed at milestones only. `fresh` and `sealed` run only when named.

Method: every run's output is checked against the other engines. `bench/run.sh` pins each benchmark to its own physical P-core and can run several in parallel. The development loop uses cycle counts with 4 jobs (about 20 s for both qlua engines over all 44 programs); milestone tables use wall time with 2 jobs. `bench/profile.sh` attributes each program's cycles to fixed categories, and `bench/ablate.sh` measures each mechanism on and off. Details and noise figures are in `bench/README.md`.

Measurement limits found during the night:

- The start address of each compiled function used to shift by 64 bytes between builds and moved single programs by up to 13% with identical code. Function starts are now aligned to 64 bytes. Size changes inside a function still move a program by 1-4%.
- The layout of the interpreter's own C code matters too. Growing one object file by 0x240 bytes moved the string library's hot functions and made strings 2-3% slower through the processor's decoded-instruction cache, with no change in the code that runs. A 2-3% difference on one program between two builds needs a second layout before it means anything.

## What exists

- Tier 1: every bytecode compiles to a stencil; values stay boxed in the Lua stack. `ljitgen.lua` turns the GCC-compiled stencil objects into tables at build time and re-lays out each stencil (jump threading, hot path first, slow blocks in a cold part).
- General tier-1 mechanisms, with their measured gain when on (ablation over core / ext):
  - inline array access: +15.3% / +12.3% (19 programs)
  - per-site table node caches for constant string keys: +7.7% / +8.1% (12 programs)
  - class lookup (`SELF` through `__index` tables): +5.7% / +6.7% (10 programs)
  - builtins computed inline (`math.sqrt`, `math.floor`, `math.abs`, `string.byte`): +2.3% / +2.3% (9 programs)
  - `==` against a constant by constant type: +1.6% / +2.1% (4 programs)
  - inline varargs and the self-call path: about +0.9% each
  - added in rounds R1-R5: method lookup on strings, inline insertion of new string keys, returns that hand the caller its base, `string.sub` / `string.char` / `type` / `select` inline, result forwarding between arithmetic instructions (numbers in the round sections below)
- Tier 2, region compiler (`ljit_r_tr.c`): loops, loop nests and function bodies with any opcode. Numbers and table pointers live in registers, field accesses use layouts seen by the inline caches, small Lua functions are inlined. An opcode without a register version runs its tier-1 stencil and comes back. Test builds check every finished region against an independent model of registers and slots (`ljit_r_trck.h`).
- Interpreter: `luaV_execute` is compiled with GCC's cross-jumping and GCSE off, which keeps one dispatch jump per opcode. Worth about 9% with the JIT off.
- Allocator: the `lua` executable uses srpmalloc (the single-threaded rpmalloc fork from Nelua), vendored under `rpmalloc/` with six fixes and Lua tuning; `liblua.a` keeps the stock allocator. `make RPMALLOC=0` builds without it.
- Library functions called without a C frame (`ljit_r_lib.c`): `table.concat`, `unpack`, `remove`, `insert`, `math.min`, `max`, `string.byte`, `char`, `lower`, `upper`, `setmetatable`.
- Sizes: about 13,900 lines of JIT source including the stencil generator and 500 lines of self-check for test builds; `lua` binary 894 KB.

## Difference from upstream Lua 5.5.1

`git diff --numstat febad3d2` over upstream files: +265 / -5 lines in 14 files (`lua.c` and `onelua.c` are byte-identical to upstream).

| file | lines | what |
|:---|---:|:---|
| `lvm.c` | +81 | JIT entry, return and back-edge hooks (plain and conditional); the dispatch attribute |
| `makefile` | +96 / -5 | JIT probe, stencil rules, generator step, extra objects, allocator switch, link-time optimization |
| `lfunc.c`, `lstate.c` | +10 each | create and free JIT data |
| `lstrlib.c`, `lbaselib.c`, `lmathlib.c`, `ltablib.c` | +12, +9, +8, +5 | aliases that export the identity of library functions for the fast paths; no code |
| `lstate.h`, `lobject.h` | +6, +5 | three fields |
| `lmem.c` | +8 | the executable's allocator called directly |
| `ldo.c`, `lcorolib.c` | +3, +4 | `coroutine.yield` without `longjmp` |
| `.gitignore` | +5 | build outputs |

With `LUA_USE_JIT` undefined, every upstream `.c` file preprocesses to the same tokens as upstream except the attribute. `make JIT=0` builds the plain interpreter.

Known behavioural differences from stock, all found by the review:

- `sizeof(Proto)` is 16 bytes larger and `global_State` 8 bytes larger (the JIT's fields), so `collectgarbage("count")` and GC pacing differ slightly in every mode, including `LUA_JIT=0`.
- The `lua` executable's allocator is single-threaded. A C module that calls the allocator obtained from `lua_getallocf` from a second thread crashes; with stock's allocator it would not.
- The JIT needs 40-120 bytes more C stack per Lua-to-C-to-Lua nesting level than stock. The interpreter's own frames are identical to stock's. `LUAI_MAXCCALLS` still ends every deep recursion in `C stack overflow`, and the upstream `cstack.lua` passes at a 450 KB stack limit in every mode.

## Correctness

One entry point: `testes-jit/check.sh` (quick, about 1 minute) and `testes-jit/check.sh --full` (5-9 minutes depending on load). State of the final tree:

- `check.sh --full`: all 18 steps pass (343 s).
- The upstream test suite passes with every function compiled, with an exit to the interpreter after every instruction, with the JIT off, and in the default mode; the full check also runs it in assert, sanitizer and stack-reallocation builds.
- 252 differential cases, each compared against the same binary with the JIT off and against the stock Lua binary in four modes.
- Six fuzz generators against the stock binary (general programs, numeric loops, call shapes, table operations, the string library, speculation), each program run with the JIT off, with default thresholds, with every function compiled, and with an exit after every instruction. Soaks during the night:
  - 600,000 programs (100,000 per generator) on the tree as of round R3: 0 differences from stock.
  - 120,000 programs (20,000 per generator) on the tree with alignment and the review fixes: 0 differences.
  - 180,000 programs (30,000 per generator) on the final tree, which includes result forwarding: 0 differences.
  - About 240 string programs in total were not compared because stock itself exceeded the time limit.
- Generators that printed values which vary under stock itself (a table address, `#t` of a table with holes) were fixed. The fuzzer now runs the reference three times and reports such a seed as UNSTABLE, apart from FAILED, so a FAILED seed always means an engine difference.
- Mutation testing: 286 registered mutation points, each removing one guard or changing one decision. All 286 are caught.
- A stencil verifier that re-decodes every re-laid-out stencil and checks it against the object code GCC produced, with rules per stencil family; a check of the final code of compiled functions (no padding executed, no entry into a forwarded variant).
- A test of hooks installed asynchronously, the way an interrupt handler does it.
- Accepted difference from stock (owner's decision, 2026-12-21): a hook installed **asynchronously**, from a signal handler or other C code that interrupts running Lua code, can be noticed a few instructions later than in stock, never earlier. It happens where compiled code does not poll and the interpreter does: forward jumps, inline table reads that find nil, string method lookup, stores to a new key or to a present key without a value, inline `string.sub`, and `#t`. Hooks set with `debug.sethook` must match stock exactly. Polling at these places cost 5.7% geomean and kept loops out of the register tier.
- Independent reviews: one before the cleanup (66 hand-made mutants, no wrong-result bug), one of rounds R1-R3 (below).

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
| home-grown pool allocator in `lmem.c`/`lauxlib.c` | moved out of upstream files | replaced by srpmalloc |

Two real bugs found by an earlier audit were in the reverted runtime code (a crash in a `table.concat` fast path and heap corruption in the pool allocator).

## Rounds R1 to R6 (2026-12-21)

Each round: several tracks in separate worktrees, then an integrator who did not write the code applies the breadth rule per mechanism through its ablation switch, runs the mutation gate and the full checks, and decides what merges. Results per round are in `bench/results/r1..r5(.md, -wall.md, -profile.md)`; round R6 kept nothing and has no results file.

Kept:

| round | mechanism | gain |
|:---|:---|:---|
| R1 | method calls on strings (`s:sub(...)`): lookup through the string metatable cached per site, verified on every use | ext +2.6%: lcs +24%, csv +9%, lzw +7%, raytrace +3% |
| R1 | new string keys stored inline when the key's main position is free and no `__newindex` applies | ext +2.3%: raytrace +17%, listrec +9%, funcs +6%, havlak +5%, eventsim +4% |
| R1 | srpmalloc for the `lua` executable; mutation harness; speculation fuzzer | speed equal to the previous pool; peak memory 5-8% higher |
| R2 | returns hand the caller its frame base | core+ext +1.9%: fib +13%, towers +8%, closures +5%, bounce +3% |
| R2 | `string.sub`, `string.char` inline, guarded on the library function's identity | core +2.0% / ext +3.0%: lcs +23%, lzw +19%, strings +15%, csv +13%, base64 +8%; validation: config +12%, tokenizer +9% |
| R3 | `type(v)`, `select('#', ...)`, `select(n, ...)` inline | core +1.5% / ext +1.1%: closures +9%, funcs +7%, template +5%, raytrace +4% |
| R4 | compiled function starts aligned to 64 bytes | neutral; removes the largest build-to-build swing |
| R5 | result forwarding: an arithmetic instruction still stores its result to the stack and also passes it in a register to an extra copy of the next instruction, which skips the reload and the type test | nbody -9.5%, spectralnorm -5.3%, matmul -3.5%, bounce -3.5% cycles; geomean -0.5 to -0.8% |

Reverted or parked, with the reason:

| round | mechanism | result |
|:---|:---|:---|
| R1 | inline `==` for two tables | one program (rbtree +7%) |
| R1 | compiling loops closed by a conditional jump in a function entered once | one program (minivm 1.62x); 7 lines in `lvm.c`; branch `parked/r1-loop-eq-osr` |
| R1 | shorter path for calls to C functions | +0.35% geomean, coroutines 6.6% slower |
| R2 | integer keys in the hash part inline | one program; `parked/r2-table-hashint` |
| R2 | float-first arithmetic layouts, division by constants | nothing beyond noise |
| R2 | leaner return stencils alone | two programs |
| R3 | self calls that skip the prologue; fixed-arity tail calls | fib only; about 1%; `parked/r3-call-selfentry-tailfix` |
| R3 | shared out-of-line call routine | a loss on five programs |
| R3 | `ipairs` iteration inline | two programs; `parked/r3-lib-ipairs` |
| R3 | inline `#t`, lean helpers for integer and string key insertion | below 1% together |
| R4 | `CallInfo` address speculation (guess the neighbour, verify against the loaded link) | no gain even at 100% hit rate; hit rate under 12% on most programs |
| R5 | forwarding a value loaded from a table or upvalue into a comparison or table access | geomean -0.26%, no program at 3%; `parked/r5-fwd-load` |
| R6 | more forwarding consumers after arithmetic: `return a + b`, storing the result into a table or upvalue, chains (`a*i+b`) | return: about 1% on fib and closures; sets and chains together geomean -0.1% (spectralnorm -3.5%, nbody -3.2%, bounce -1.6%); kept as patches on `parked/r6-fwd-consumers` |

Two things caught at integration that the tracks' own checks had passed:

- R2: the two kept mechanisms were each correct and broke each other. The new inline builtins stored the old kind of return address after the call track had changed what a return expects, so a compiled Lua function named `sub` called from such a site resumed its caller with the wrong base. Fixed with a case that fails on the unfixed binary. Integrators now read each track's stencils against the others' protocol changes.
- R5: a builder reported richards -6.6% for forwarding; the gate re-ran it three times and found noise (richards executes almost none of the forwarded pairs). The same gate later refused the mechanism over a repeating 2% loss on strings until a second engineer showed, with a padding-only build, that the loss came from the interpreter binary's layout.

Result forwarding is the mechanism to look at twice. It passed the rule on the count of programs (four gain 3% or more, in two sessions, with fewer instructions executed), but all four are float-arithmetic code, the geomean gain is under 1%, and it costs 24 KB of binary and about 350 lines. `-DJIT_ABL_NOFWD` builds without it.

## Afternoon of 2026-12-21: register tier, builtins, revived mechanisms

The owner relaxed the breadth rule during the day: a mechanism may merge when it is a coherent, general language or library feature even if one or two suite programs show the gain, provided no program is slower beyond noise and it is not shaped around one benchmark; work that makes the JIT fragile or needs large changes in upstream files is to be avoided. Results: `bench/results/d21b.md` (cycles), `d21b-wall.md`.

A census came first (`bench/census.sh`, `bench/results/t2-census.md`): over the 32 studied programs the register tier ran 9.4% of executed bytecodes, 48.9% ran in loops it refuses, and 36.9% ran outside any loop. Loops are refused mostly over things that run on most iterations: calls (24 programs), constant-key fields (14), method calls (13), `#` (11).

Merged, each after an independent gate:

| mechanism | gain | cost |
|:---|:---|:---|
| values beyond the registers live typed in their Lua slot | heapsort -3% cycles (its main loop was rejected before) | JIT files only |
| table-growth exits do not count toward giving a loop up | sieve keeps its fill loop in the register tier; needed by bigint | JIT files only |
| `math.floor`, `math.sqrt`, `math.abs` as register operations in loop regions | bigint -18% cycles, -41% instructions | JIT files only |
| the math library inline in tier 1: 18 functions through one mechanism | base64 -12%, nbody -8%, raytrace -3%, eventsim -3%; geomean -1.2 to -1.4%, validation -1.6 to -1.8% | `lmathlib.c` +1 line (one export of the registration array) |
| loops closed by a conditional jump (`repeat ... until`) get compiled | minivm +71%; geomean about +2% | `lvm.c` +7 guarded lines |
| inline `ipairs` iteration | havlak +7%, deltablue +5% | `lbaselib.c` +1 alias line |
| integer keys in the hash part | minivm +8%, base64 +3.5% | none |

A hook bug was found and fixed on the way: in the exit-stress test mode, a hook installed asynchronously was noticed earlier than stock notices it, giving extra count and line events. Hooks set with `debug.sethook` were never affected (11 programs, count periods 1-8 and line hooks, seven modes: identical to stock).

Merged in the evening: inlining of small pure Lua functions into loop regions (branch `jit-t2-p12`). spectralnorm -32% cycles; nothing else gains. Its first gate found a wrong-result bug in an alias analysis; that analysis was replaced by a complete structural rule, and about 110,000 further fuzz seeds found nothing. About 650 lines.

A second census asked how much loop code is abandoned over something rare (`bench/results/t2-abandon.md`). Little: treating blockers that run on under 5% of iterations as region exits would open 1.2% of bytecodes on average; regions given up cost 0.03% in the worst program; one type-merge rejection and one entry-type miss exist in the whole suite.

Two hook differences found that day (extra events when a hook is installed asynchronously just before a `RETURN`, or around `CLOSURE` and `NEWTABLE`) are fixed on `jit`, with three more of the same kind. What remains is the accepted difference described under "Correctness".

Measurement note: the first math-builtin build made binarytrees 3% slower although it calls no math function. The cause was `NEWTABLE`'s common path running through its cold part, whose position moved when an unrelated stencil's cold part changed size.

## Evening of 2026-12-21: runtime work, and what limits numeric code

Cycles against the previous `jit` (0497b380), clean builds of exact commits, min of 5:

| | core (12) | ext (20) | validation (12) | fresh (10) | sealed (10) |
|:---|---:|---:|---:|---:|---:|
| landed as 79281489 | -3.9% | -9.3% | -9.6% | -9.0% | -7.1% |

Landed:

- Link-time optimization and `-O3` for the JIT build. The stencils are unchanged. `make LTO=0` gives the old build.
- Eleven library functions found by address and run without a C frame.
- `NEWTABLE` builds the parts of a small table in one helper.
- Appending to a full array resizes it without counting every key. Same sizes as stock. odesolve -17%, leastsq -10%, havlak and csv -6%; nothing on the sealed numeric programs.
- Hooks installed asynchronously are no longer noticed where stock cannot notice them.

Rejected:

- Removing the math stencils selected by name (361 lines). The 44 older programs showed +0.2%, but sunclock got 50% slower, montecarlo 12% and odesolve 6%.
- A first array size of 4 instead of 1: faster, but `#t` of a table with holes could differ from stock.
- Profile-guided optimization: about 2.7% more, but the profiles go stale.
- Extending the inlining of the present tier 2: only spectralnorm gains, on any suite.

Total regions (branch `spike/total-regions`, prototype, de04c17d): one compiler for loops, nests and function bodies; an opcode without a register version runs its tier-1 stencil and control comes back into the region. Cycles / instructions against 0497b380, append fix included:

| programs | total regions | append fix alone |
|:---|---:|---:|
| sealed, numeric (5) | -10% / -14% | 0% / 0% |
| sealed, other (5) | -2% / -3% | -1% / -1% |
| fresh, numeric (5) | -15% / -18% | -8% / -6% |
| known numeric (13) | -18% / -19% | 0% / 0% |
| known other (19) | -4% / -6% | -1% / -1% |

- It helps numeric code in general and little else. nbody takes 0.45x the cycles, matmul 0.88x, bigint 1.00x.
- Accepting every opcode is not what makes the gain: loops alone gain 0.5% on fresh numeric programs. Function bodies, inlining and table pointers are needed together.
- The prototype is not ready: 34% slower than the present tier 2 on an all-float spectralnorm, too many stencils, no mutation points.
- Hand-written regions (branch `spike/ceiling`) put the limit of this approach at roughly 0.8x to 0.9x LuaJIT over the 32 studied programs. Compiled code alone does not reach parity.

## 2026-12-22: total regions merged, block versioning studied

**Total regions** (1eca6715) replace the loop compiler. Cycles / instructions against 79281489, clean builds:

| programs | cycles | instructions | speed vs LuaJIT, before and after |
|:---|---:|---:|---:|
| known numeric (13) | -27% | -32% | 0.46 to 0.62 |
| sealed numeric (5) | -15% | -18% | 0.71 to 0.83 |
| fresh numeric (5) | -10% | -14% | 0.56 to 0.62 |
| known other (19) | -2% | -6% | 0.76 to 0.77 |
| sealed and fresh other (10) | 0% | -2% | no change |
| validation (12) | +0.5% | -3% | 0.70 to 0.70 |
| all 64 | -9% | -13% | 0.65 to 0.71 |

- nbody 0.26 to 0.56, matmul 0.39 to 0.54, mandelbrot 0.81 to 0.86, bigint 0.68 to 0.90.
- Cost: about 2,000 lines, 500 of them the self-check, and 70 KB of code.
- Known slowdowns: about 2-3% on deltablue, roadroute and havlak, about 5% on the validation program observer. In the study programs it is mostly one-time compile cost (1.4-3.2 ms per run).
- Six bugs found by an independent reviewer passed the full check at that time: a wrong idea of which register or slot holds a value (four), an upvalue that is a slot of the running frame, and one `CallInfo` counted differently. The self-check now finds this class directly: with the bugs put back it raised 23 alarms in 320 random programs, of which only 6 printed a wrong result.

**Lazy block versioning**: studied by measurement, stopped (`bench/results/versioning-study.md`). With all its own costs at zero it could save at most 4.9% on numeric and 4.6% on other programs in place of both tiers, 4.1% and 2.4% in place of the region compiler. It would delete about 660 lines and need 470-600.

**Removal pass** (a1ebbb4a), merged: 852 fewer lines of JIT source, 518 fewer lines of tests and tools, the executable 53.5 KB smaller, 217 fewer stencils. Cycles over the 42 study programs -0.3%, validation -1.5%, sealed numeric +0.9% (+2.1% instructions), sealed other -0.7%.

- Gone: result forwarding (total regions do its work; raytrace +3.6% over eight code layouts, the sealed program imagefilter +5%), separate compare stencils for backward jumps, five math builtins no program uses, some register-preserving copies in tier 2, several switches and dead code.
- Every remaining mechanism was switched off once; the costs are in the table "Ablation of 2026-12-22" below. Those that gain little on average but have one program with a real loss are under "Decisions for the owner".
- One commit of the pass (679b8399) cost ordinary numeric loops more than the study programs showed. In 29 small loops written for it, parts of it mattered and are back (67 lines, 8 KB): register-preserving copies of global and module access, of seven builtins, of `#t` in inner loops and of `t[1]`; and `#t` of an exactly full array is now computed inline. Those loops take 9.7% fewer cycles than right after the pass.
- Three more pieces came back after timing them one by one on the sealed programs: the register-preserving copies of `t[k]` and of global writes, and the state "integer or float" where paths meet (17 lines net, 2.4 KB; up to -56% cycles in the loops that need them). Two others stay out: bit operations (can lose) and the integer loop with its count in memory (50 lines, no gain).
- Balance of the whole pass, over all 64 programs: 0.2% fewer cycles than before it. Sealed numeric still +0.7% cycles (+1.5% instructions), mostly the program imagefilter without result forwarding.
- Lesson: the 42 study programs did not show these losses, small loops in ordinary styles did. `bench/loops.sh A B` compares two binaries on 38 of them; use it for any removal in tier 2.

**Table facts** (branch `spike/table-facts`, 5da5cf3b, not merged): a table's layout and a field's type are checked once per region and remembered. bounce -10%, nbody -8.5%, minivm -5% cycles; nothing on the 32 fresh, sealed and validation programs. 86 lines, no larger binary. See "Decisions for the owner".

**Address lists over loops** (an outside proposal): not tried. By its own count 96% of the use is in three programs, and it needs two versions of each loop.

**C runtime, second round** (bfe08cb3), merged. A profile of the non-numeric programs by C function and against LuaJIT came first. Cycles against 1eca6715: sealed other -5.0%, fresh other -6.2%, known other -6.6%, validation -1.5%, numeric groups 0 to -2.6%, all 64 programs -3.4% (0.72x to 0.75x LuaJIT in cycles).

- The executable's allocator is inlined in `lmem.c`: binarytrees -12%, funcs -9%. Other allocators behave as before.
- `string.format` of `%s`, `%d` and `%%` without a C frame or printf: accesslog -16%, csv -12%. Not `%f`: a first version that took it was faster (template -21%) only because it skipped a buffer that stock allocates, so `collectgarbage("count")` differed.
- `coroutine.yield` returns to `lua_resume` instead of `longjmp`: coroutines -46%.
- `ipairs` without a C frame: entities, scriptlang, neuralnet 1-3%.
- Left out: `tonumber` without strtod, `next`, `rawget`, `getmetatable` (too little gain); faster pattern matching (level with LuaJIT already); inherited fields in the slow table path (two programs, 87 lines).

**Method cache for `obj:method()`** (branch `spike/objects`, 03fffd48), studied, not merged. One cache per state, keyed by class and name, in place of the inline class lookup; writes to a class table clear it.

- Known object and text programs -2.7% cycles (deltablue -27%, minivm -9%, towers -6%, bounce -5%). The 32 fresh, sealed and validation programs: 0%. It costs 323 more lines, 23 of them in Lua's core files, and a class whose method is replaced on every iteration runs twice as slow.
- A first form with a cache per call site gained twice as much on the known programs and made the validation program matrixlib 29% slower.
- Without hooks in the core files only deltablue gains.
- The same study found no cheaper call and return (at most 1% with the checks removed). Inlining larger functions helps only towers (-27%). Removing temporary tables would help raytrace, but is out of scope.

**Second numeric study** (branch `spike/numeric2`, 9f7e7698, on b0cd127c), not merged. Our code runs about 2.2 times LuaJIT's instructions on the 17 numeric study programs. Shares of our instructions: array access 23% (size, tag, index, pointer, load), code outside regions 28%, slot loads and stores 8.5%, register moves 4.5%, table layout checks 4%.

- Items of a counted loop checked once, on entry (`for i ... a[i]`): matmul -26.5% cycles, spectralnorm -15% (both measured together with the next item), sealed fftfilter -4%. Nothing on the other sealed numeric programs, validation (instructions +-0) or the 38 small loops. 244 lines, 24 KB; 6 of its 11 mutation points are not caught yet. Loops that can be left early are excluded, so they do not pay for the check.
- `ipairs` loops inside regions: neuralnet -15%, montecarlo -3.5%, sealed numeric -0.8%; validation and sealed other +0.4% and +0.7%. 245 lines.
- Little or nothing: more registers, loads straight into their register (0% cycles), no polls (-0.7%). By reading only: superinstructions (at most one instruction per site). Not measured: numbers in registers across calls that are not inlined.

**Numeric work outside regions** (9dc51819, 2ef2c960), merged. Of the instructions of the 17 numeric study programs 28% run outside regions: tier-1 code 11%, libm 4%, helpers 3%, array growth, malloc and GC 2% each, the rest 4%. Loop and function bodies stay in tier 1 almost only through the cost rule.

- Appending to a full array allocates, copies and frees by itself what `luaH_resize` would (same sizes, allocator calls and errors), also for `t[1] = x` and `table.insert`: odesolve -10% cycles, leastsq -5%.
- The cost rule asks for 30% of the instructions in registers, not 45%: 0.0% on the 42 study programs, 6-26% fewer cycles in five of the 38 small loops.
- Both: numeric study programs -1.4% cycles, all 42 -0.7%, small loops -2.5%, sealed numeric -1.4%, sealed other -0.8%, validation +0.3% (noise: three programs that looked slower do not differ with 41 runs).
- Not merged: a scratch register per node (0%; `spike/outside-scratch`). libm (55% of sunclock) stays, for identical results.

**Independent review of everything merged after total regions** (1eca6715 to 3102c370). One bug: a crash when a C host's hook had yielded in a coroutine, was removed, and compiled code then called `coroutine.yield` (`resume`, ldo.c, did not see the new suspension; since a256d5d4). Lua code alone cannot reach it. Fixed in e9edbcf2 with a case in `asynchook.c`. No difference in about 15,000 generated programs, nor with failing allocations, in array growth, allocator, `string.format`, `ipairs`, tier 2 and the removals. Replacing `_ENV` inside loops was tested afterwards, also under asan: no difference.

The full check of the fix passed 17 of 18 steps. In fuzz-reg one seed was UNSTABLE: stock prints different values of dead stack slots in about 0.7-2% of its runs, and prints the same variants as the JIT. That step alone passed when repeated.

**Three changes chosen by the owner** (d0a006f4, 31707aea, 569c7a6e), merged. Two help programs that the owner named as goals and gain little elsewhere.

- Table facts: the layout of a table is checked once per path. nbody -8% cycles, bounce -11%; 128 lines net.
- Floats of an array read by a loop's index are checked once, in the loop's first iteration, as one more kind of fact: matmul -22%, spectralnorm -14%, sealed fftfilter -5%; 175 lines net. Integer items were left out (no gain in cycles). A loop that can be left early, or that is a region of its own, does not check.
- GCC `--param=inline-unit-growth=80` in compile and link: -1.0% over 64 programs, executable 784 to 890 KB.
- All three, cycles: the 42 study programs -2.9%, sealed numeric -1.8%, sealed other -1.6%, validation -1.8%. Most of the gain on unseen programs is GCC's.
- Two rules for later work: a builtin compiled inside a region must not write a table, and a stencil that resizes an array without leaving the region must call `nofacts`. The self-check would not notice.
- Full check: 18 of 19 steps, 277 of 277 mutation points. fuzz-reg stopped at a seed that varies under stock itself; `fuzz.sh` now judges such a seed by whether stock prints the same, and the step passes in full.

**Slow paths of regions are exits** (c12dd5bb), merged. A typed load that misses no longer runs a tier-1 stencil of its own to learn the type: the exit looks at the value. 96% of that code never ran. Tier-2 code of the 42 study programs 5.8 to 4.1 MB, 33 lines fewer, cycles and instructions 1.000 over 64 programs. Full check: 19 of 19 steps, 277 of 277 mutation points.

**Versions of regions** (c9865fe8), merged: the owner's second look at lazy block versioning, wanted for simpler and sturdier code at equal speed.

- The pure form is out. Registers chosen block by block, simulated in today's compiler, cost +19% on known numeric programs (mandelbrot +91%, nbody +89%).
- What was built: registers for whole loops as before. A check that keeps failing compiles another version of the region with the type seen and goes on there; the check is linked to it. Only the place that failed gets less typed (one type, any number, any value), so the chain ends by itself; 128 KB of code per region is the limit. This replaces the feedback table, recompiling, retired code and giving up after three tries.
- Cycles against the state before: all 64 programs -0.4%, sealed numeric -4.4% (imagefilter -18%), known numeric +0.4%, validation 0.0%; neuralnet +3%, ruleengine +3%, odesolve +2% (mostly compile time). Six of 14 small loops with changing types gain 21-74%.
- Size: +103 lines; with the exits above +70.
- An independent review found one bug, fixed before the merge: a link could enter a version that had inlined a function since freed. All ways into region code now pass one check (`tr_room`, see `emitentry`), with a mutation point for each kind of link. The review ran about 5,700 programs with changing types otherwise clean.
- Full check: 19 of 19 steps, 286 of 286 mutation points.

### Ablation of 2026-12-22

Cost of switching a mechanism off, geomean % cycles over the 42 core, ext and fresh programs; noise 0.1-0.2.

| tier 1 | all | most affected | tier 2 | all | most affected |
|:---|---:|:---|:---|---:|:---|
| class lookup | 7.4 | richards 125 | versions by type | 18.0 | |
| node cache | 6.1 | richards 65 | table pointers in registers | 6.4 | |
| inline FORPREP | 2.7 | nbody 68 | typed load, table in memory | 4.2 | spectralnorm 199 |
| string methods | 1.9 | lcs 50 | field access | 3.6 | bounce 69 |
| inline `ipairs` | 1.9 | neuralnet 34 | inlining | 3.3 | spectralnorm 239 |
| condition with jump back | 1.6 | minivm 104 | function bodies | 3.3 | bounce 91 |
| `string.sub`, `char` | 1.6 | lcs 30 | untyped load, table in register | 3.1 | fannkuch 39 |
| array append | 1.6 | odesolve 20 | loop nests | 2.4 | nbody 66 |
| math except floor, abs, sqrt | 1.3 | sunclock 53 | upvalues in registers | 2.3 | heapsort 31 |
| `==` by constant type | 1.3 | listrec 36 | late copies | 1.8 | spectralnorm 71 |
| lean key insertion | 1.1 | raytrace 19 | typed fields | 1.6 | bounce 33 |
| `type`, `select` | 1.1 | funcs 10 | math operations | 1.5 | bigint 47 |
| library calls without C frame | 1.0 | lcs 17 | untyped store, table in register | 1.2 | fannkuch 17 |
| set to nil | 0.7 | towers 19 | first iteration apart | 0.9 | spectralnorm 23 |
| return with base | 0.6 | fib 10 | function identity | 0.6 | spectralnorm 15 |

### Final verification (postponed until the design is settled)

- Not reached by the review of 2026-12-22: arrays above 2^24 items, a host that defines `luai_userstateyield`, size-class borders of the inlined allocator paths.
- 50,000 or more seeds per generator on the final tree, mostly `reg` and `t2`, also with 1 and 2 registers (`LUA_JIT_T2REGS`); the last bug showed up in 1 of 12,000 programs.
- The same with the region cost limit off (`TR_MINGAIN 0`), under the address sanitizer and with the hardstack build.
- Asynchronous hooks beyond the current test; thread sanitizer over several states.

## Tier S: built, correct, not merged

A second, specializing tier was built in new files over five stages and went through four independent gates. It is parked on branch `parked/tier-s` (commit 3fb1189b, about 2,300 lines of JIT code and 500 of tests) and is not in `jit`.

What it does: a second compiled body per hot function. Every value stays in its Lua stack slot. Compile-time facts about slot types and table layout let its stencils skip checks. A failed guard continues in tier-1 code at the same instruction with nothing to write back. A cost model decides which functions get a body.

Correctness: clean at every gate. 73 mutation points, none of the tier's own survived. 20,000+ fuzz seeds against stock in ten modes. Upstream suite in seven modes.

Speed at the last gate, same binary with the tier on and off, cycles:

- Core+ext geomean +1.05% in two sessions. bounce +18% and spectralnorm +4% are the only programs gaining 3% or more; without bounce the other 31 programs come to +0.4%.
- No program more than 2% slower in both sessions. The earlier losers (fannkuch, sieve, fib) were fixed by general means: code layout, a direct hand-off to tier 2, and an entry cost in the benefit model.
- Validation geomean 0.1-0.3% slower with the tier on in all three sessions.

Verdict under the breadth rule: fails. The gain rests on one program and the validation suite does not gain.

What would change the verdict: facts that survive modulo, global access and `#` (planned, not built), and a lower fixed cost for functions that never pay back (triggers alone cost 0.3-0.7%).

## Independent review of rounds R1-R3

Three reviewers who wrote none of the code attacked what rounds R1-R3 added, by area (calls and returns; inline library functions and string methods; table fast paths and the allocator). A finding needed a program whose output differs from stock. A fourth engineer reproduced each finding and fixed what was confirmed.

Confirmed and fixed, each with a case that fails on the old binary:

- The older inline builtins (`math.sqrt`, `math.floor`, `math.abs`, `string.byte`) skipped the stack-room check a real C call makes. In deep recursion `stack overflow` was raised two lines later and five levels deeper than in stock. They also skipped the `CallInfo` a real call allocates, so `collectgarbage("count")` was 64 bytes lower.
- Inline builtins did not leave the library function's pushed values in the dead stack slots above the call. `debug.getlocal` on `(temporary)` slots showed different values than stock.

Test gaps closed: mutation points and cases for the hook checks after a tail-called C function and after a `__close` handler, and for the stack and `CallInfo` guards of every inline builtin.

Attacked and held: adjusted and multiple results, tail calls, `__call`, C functions calling back into Lua, coroutines and yields across every boundary, error positions and tracebacks, hooks of every kind, stack reallocation, to-be-closed variables, and every argument class of the inline builtins against the library source.

Confirmed and not fixed: the three behavioural differences listed under "Difference from upstream".

Test gaps left open: no case compares GC pacing with stock (it would fail today because of the `Proto` size); srpmalloc does not run under the Lua suite with its own assertions or a sanitizer in the gate (a hand-made run passed); the asynchronous-hook scenarios for the inline builtins are not wired into the mutation run.

## Decisions for the owner

- Small mechanisms that gain 0-0.2% on average but matter to one program: second cache way (eventsim 8-10%), inline varargs (closures 10%), inline tail call (scriptlang 6%), self-call path (fib 3%), method variant of the class lookup (bounce 3%), upvalues of inlined closures (sunclock 10%). Kept for now.
- Tier S (branch `parked/tier-s`): correct by every test, +1% on the studied programs, flat to slightly negative on the validation suite, about 2,300 lines. Not merged under the breadth rule. Merge it, continue it, or drop it.
- The `lua` executable's allocator (srpmalloc) is single-threaded by design. Keep it as the default, add a lock (cost to be measured), or default to `RPMALLOC=0`.
- Memory accounting differs from stock by 16 bytes per function prototype. Accept it, or move the JIT's per-function fields out of `Proto` (more upstream lines).
- The string-library fast paths removed in the cleanup were worth about 4% geomean (strings, json). They can come back only as edits to `lstrlib.c` or as a second implementation of library semantics on the JIT side; both were judged against the rules so far.

## Open items

- A build-wide alignment rule for the interpreter's C functions would make 2-3% comparisons less sensitive to layout. Not tried.
- Portability inventory done (stencil sources compile for arm64 and riscv64 with small shims; GCC 16 has no `preserve_none` on riscv64). Backends not started; deferred until the architecture is settled.
- Branches: `jit` is the working branch with its full history. `jit-clean` is a short series of commits of an older tree (morning of 2026-12-21) and has not been refreshed. Parked experiments are under `parked/`.

## Results (2026-12-21, morning; the current table is `bench/results/d22c-wall.md`)

Wall time, min of 3 runs. Source: `bench/results/final-wall.tsv`.

| core | stock (s) | LuaJIT (s) | qlua interp (s) | qlua JIT (s) | JIT vs stock | JIT vs LuaJIT |
|:---|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.395 | 0.154 | 0.269 | 0.142 | 2.78x | 1.08x |
| closures | 0.302 | 0.105 | 0.253 | 0.098 | 3.07x | 1.07x |
| fannkuch | 0.300 | 0.066 | 0.303 | 0.091 | 3.30x | 0.72x |
| fib | 0.316 | 0.029 | 0.292 | 0.076 | 4.16x | 0.38x |
| heapsort | 0.293 | 0.107 | 0.277 | 0.123 | 2.38x | 0.87x |
| json | 0.304 | 0.187 | 0.280 | 0.196 | 1.55x | 0.95x |
| mandelbrot | 0.309 | 0.034 | 0.294 | 0.043 | 7.21x | 0.80x |
| nbody | 0.298 | 0.025 | 0.293 | 0.097 | 3.07x | 0.25x |
| richards | 0.310 | 0.045 | 0.294 | 0.088 | 3.51x | 0.51x |
| sieve | 0.301 | 0.103 | 0.296 | 0.147 | 2.05x | 0.70x |
| spectralnorm | 0.443 | 0.018 | 0.454 | 0.115 | 3.87x | 0.16x |
| strings | 0.296 | 0.120 | 0.292 | 0.186 | 1.59x | 0.64x |

| ext | stock (s) | LuaJIT (s) | qlua interp (s) | qlua JIT (s) | JIT vs stock | JIT vs LuaJIT |
|:---|---:|---:|---:|---:|---:|---:|
| base64 | 0.322 | 0.133 | 0.294 | 0.211 | 1.52x | 0.63x |
| bigint | 0.324 | 0.078 | 0.342 | 0.143 | 2.27x | 0.55x |
| bounce | 0.329 | 0.020 | 0.331 | 0.106 | 3.11x | 0.19x |
| coroutines | 0.326 | 0.110 | 0.322 | 0.224 | 1.46x | 0.49x |
| csv | 0.332 | 0.170 | 0.301 | 0.232 | 1.43x | 0.73x |
| deltablue | 0.302 | 0.068 | 0.273 | 0.170 | 1.78x | 0.40x |
| eventsim | 0.324 | 0.147 | 0.301 | 0.171 | 1.90x | 0.86x |
| funcs | 0.342 | 0.064 | 0.259 | 0.182 | 1.88x | 0.35x |
| havlak | 0.349 | 0.145 | 0.274 | 0.222 | 1.57x | 0.66x |
| lcs | 0.340 | 0.067 | 0.316 | 0.136 | 2.49x | 0.49x |
| listrec | 0.339 | 0.089 | 0.300 | 0.119 | 2.86x | 0.75x |
| lzw | 0.335 | 0.203 | 0.318 | 0.212 | 1.58x | 0.96x |
| matmul | 0.329 | 0.031 | 0.314 | 0.074 | 4.44x | 0.42x |
| minivm | 0.370 | 0.075 | 0.349 | 0.167 | 2.22x | 0.45x |
| queens | 0.337 | 0.147 | 0.327 | 0.151 | 2.24x | 0.97x |
| raytrace | 0.327 | 0.028 | 0.279 | 0.151 | 2.16x | 0.18x |
| rbtree | 0.342 | 0.168 | 0.325 | 0.184 | 1.86x | 0.91x |
| template | 0.343 | 0.135 | 0.313 | 0.251 | 1.37x | 0.54x |
| towers | 0.353 | 0.031 | 0.329 | 0.077 | 4.60x | 0.41x |
| wordfreq | 0.323 | 0.203 | 0.316 | 0.239 | 1.35x | 0.85x |

| validation | stock (s) | LuaJIT (s) | qlua interp (s) | qlua JIT (s) | JIT vs stock | JIT vs LuaJIT |
|:---|---:|---:|---:|---:|---:|---:|
| config | 0.345 | 0.168 | 0.315 | 0.229 | 1.51x | 0.73x |
| exprparser | 0.330 | 0.267 | 0.281 | 0.195 | 1.69x | 1.37x |
| gamelogic | 0.333 | 0.125 | 0.319 | 0.149 | 2.24x | 0.84x |
| inventory | 0.326 | 0.174 | 0.307 | 0.220 | 1.48x | 0.79x |
| matrixlib | 0.327 | 0.008 | 0.315 | 0.184 | 1.77x | 0.04x |
| memoize | 0.347 | 0.173 | 0.303 | 0.237 | 1.46x | 0.73x |
| observer | 0.349 | 0.198 | 0.338 | 0.133 | 2.63x | 1.49x |
| pathfinding | 0.318 | 0.152 | 0.314 | 0.164 | 1.94x | 0.93x |
| queuesim | 0.346 | 0.126 | 0.314 | 0.202 | 1.71x | 0.62x |
| statemachine | 0.338 | 0.105 | 0.303 | 0.181 | 1.87x | 0.58x |
| textwrap | 0.317 | 0.155 | 0.301 | 0.225 | 1.41x | 0.69x |
| tokenizer | 0.348 | 0.073 | 0.300 | 0.147 | 2.37x | 0.50x |
