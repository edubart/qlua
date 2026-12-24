# JIT report

A copy-and-patch method JIT for Lua 5.5 on 64-bit little-endian machines: Linux on amd64, arm64 and riscv64, and Windows on amd64, built with GCC or, on amd64 and arm64 Linux, clang. No tracing, no assembler at run time, no library dependencies.

## Where it stands (2026-12-23)

Geomeans of wall time (medians of paired rounds) over the 32 programs of `bench/README.md`, on an i9-14900K; above 1 means faster. Each program takes about 0.6 s in stock Lua. Per program: `bench/results/current.md`.

| programs | JIT vs LuaJIT 2.1 | JIT vs stock Lua 5.5.1 | tier 1 only vs stock | interpreter vs stock |
|:---|---:|---:|---:|---:|
| numeric (19) | 0.69 | 5.97 | 2.80 | 1.04 |
| other (13) | 0.71 | 3.35 | 2.69 | 1.25 |
| **all 32** | **0.70** | **4.72** | **2.75** | **1.12** |

The goal, 1.0x LuaJIT, is not reached.

| other programs, all by authors who do not know the JIT | JIT vs LuaJIT | before round 3 |
|:---|---:|---:|
| 40 numeric programs, from which round 3 took its ideas | 0.79 | 0.72 |
| 8 numeric programs that nobody had read until that round was over | 0.63 | 0.63 |
| 20 numeric programs written after round 3, unread by all who work on the JIT | **0.80** | 0.74 |

| everyday programs, not numeric (2026-12-23) | JIT vs LuaJIT | vs stock |
|:---|---:|---:|
| 40: text, data structures, application logic, small languages | 1.03 (0.97 without one program at 12.9, which LuaJIT compiles again and again) | 1.88 |
| 20 others, unread by all who work on the JIT | 1.02 | 1.80 |

They spend 66% of their cycles in Lua's C functions, 20% in code of tier 1, 13% in regions; pattern matching alone takes 16.6%.

**Do ideas carry over to programs that nobody has read?** On these 20, cycles: the first two numeric rounds of 2026-12-23 -4.3%, round 3 -8.7%, together -13.3% (0.71 to 0.80 of LuaJIT; no program slower). Round 3, whose ideas came from causes counted over 40 programs, gave -9.2% on those 40, so it carries over almost fully. Two sets of 8 had said otherwise (-3%, -0.4%, -1%): eight programs are too few to judge by. (The authors of the 20 did not read the project; their sessions showed them some commit titles.)

- **Compiling** takes 0.1 to 10 ms, under 5% of a run except for matrixlib (21%).
- **Short runs** (2 to 20 ms in stock, `bench/results/current-small.md`): 1.92x stock, 0.73x LuaJIT. Tier 1 compiles a function after 64 calls or loop turns, tier 2 a loop or function after 1024 more and a new version after 256 failures of a check for each 2 KB of code and version there are. With 64 for all three, short runs were at 1.80x; with 4096 for tier 2, spectralnorm lost 4% in normal runs.
- **Peak memory** is 1.4 times stock's and 1.2 times LuaJIT's.
- Furthest behind LuaJIT: raytrace 0.22 (temporary objects), motor_tuning 0.29 (closures), calendar 0.32, fib 0.37 (calls), matrixlib 0.38, array3d 0.40.
- Open question: coroutines rarely (about 1 process in 80, once in all runs of a set) takes 30 to 65% more cycles for the same instructions. Older versions do too.
- Level or ahead: photo_filter, binarytrees, sort, json, sparse, fish_school, minivm; mandelbrot, coroutines and bigint within 5%.
- Older numbers cannot be compared: until 2026-12-22 there were 64 programs in five suites (42cddb14: 0.82x LuaJIT, 2.93x stock).
- Object and text programs spend about half of their cycles in C: strings, tables, allocation, garbage collection.

## Goal and rules

- Beat LuaJIT on a broad set of programs, with Lua 5.5; the work goes on until that is true. Fast numeric code in general (nbody, mandelbrot, matmul, bigint) is a goal of its own.
- Correctness, then efficiency, then simplicity. Between two solutions that do about equally well, the simpler one wins.
- Machine code comes from stencils compiled by GCC at build time; machine-specific code stays in few files, so that arm64 and riscv64 can follow.
- Every mechanism earns its size. General mechanisms are preferred, and a change needs a gain on programs it was not tuned on. Exceptions are the owner's decision (table facts and array items were one).
- Behaviour equals stock Lua, with errors, hooks, the debug API and the collector. Every guard has a test that fails without it.
- Time and CPUs are limited: a test runs where its answer is worth the wait. Fast tests while writing, review beside the checks, new random programs on idle CPUs, everything on all machines at milestones (`testes-jit/README.md`).
- No tuning for single programs. After a large round, somebody who has not seen the JIT writes a few new programs; they are timed once.

## How it works

- **Tier 1** (`ljit.c`, `ljit_r_*.c`, `ljit_s_*.c`): every bytecode becomes a stencil; values stay on the Lua stack. Inline caches for string keys and classes, inline array access, common library functions without a C frame.
- **Tier 2** (`ljit_r_tr.c`, `ljit_s_t2.c`, `ljit_s_tm.c`): compiles regions, that is loops, loop nests and function bodies, with any opcode.
  - Numbers and table pointers are in registers, chosen for the whole region.
  - An opcode without a register form runs its tier-1 stencil and comes back.
  - Small Lua functions are inlined. Of others, as recursive functions, the ways to a return that have no effect are inlined, and where it takes another way the call is made for real from the start (`part` in `inlinefn`), without looking again at what is known: the function, its entry, the room.
  - Some C functions have code in regions (table `builtins`): the common ones of `math`, also those that call the C library (`exp`, `sin`, ...; so does `^`), and `assert` of a true value. Whether a global still is the function expected is checked once per path.
  - Metamethods that are Lua functions (`__index`, `__newindex`, arithmetic, `#`) run without a C frame, and small `__index` and `__newindex` functions are inlined; comparisons and `..` go through C. The method found on an object is known at the next call.
  - Tables of constructors that nothing needs as tables are not created (`ljit_r_virt.h`): their fields are slots of the region, also through inlined functions, methods and operators. Exits create those that are still in use. A constructor whose tables get real for the most part creates them at once.
  - Code that never ran (a global whose cache is empty) leaves the region.
  - What is known about a table (layout, field types, floats in an array) or a function is checked once per path.
  - The first turn of an innermost loop without calls is compiled on its own, so that the others start with what it found out. Fields, globals and items that the loop does not change are loaded in that turn only, also in inlined functions; the others have them in a register or in a stack slot of the region.
  - A check that keeps failing compiles another version of the region with the type seen, and goes on there. Only the place that failed gets less typed. Nothing is recompiled or thrown away.
- **Generator** (`ljitgen.lua`): turns GCC's object files into tables at build time and lays each stencil out again, hot path first.
- **Allocator**: the `lua` executable has its own (`lrpalloc.c`), single-threaded, written for Lua after rpmalloc. `liblua.a` keeps the C library's. `make RPMALLOC=0` builds without it.
- `make JIT=0` builds the plain interpreter.
- **CPUs**: on amd64 the default build (GCC, clang, Windows) needs x86-64-v3: AVX2, BMI1/2, LZCNT and MOVBE, as in Haswell (2013), Zen (2017) and newer. `make MARCH=x86-64` builds for every amd64. On an older CPU `lua` says so and stops; programs that link `liblua.a`, and builds with `RPMALLOC=0`, die of an illegal instruction there.
  - For the C code it gains nothing on an i9-14900K (+0.27% cycles on the 32 programs). The stencils of tier 2 use it: float arithmetic is `Fd = Fa op Fs`, the second operand a register, constant or slot, and typed loads go straight to their register. That took the stencils from 3,200 to 10,600 and the executable from 1.8 to 2.3 MB; the generator makes their tables, so the start of `lua` got no slower.
  - Results do not change: `-ffp-contract=off` keeps GCC and clang from forming fused multiply-adds.
- **With a profile**: `make pgo` (GCC only, 25 s on 16 E-cores) builds `pgo/lua` and `pgo/liblua.a` with a profile of the programs that `testes-jit/train.sh` runs (the benchmarks, the programs and libraries of the test suite), with the JIT and without. The build in the main folder, the tests and all numbers in this report are without it.
  | cycles against the default build | 32 benchmarks (trained on) | 34 numeric programs (not trained on) | 44 older benchmarks, many with strings and tables (not trained on) |
  |:---|---:|---:|---:|
  | two copies of the default build (noise) | -0.3% | -0.3% | -0.1% |
  | `-march=native` alone | -0.2% | -0.3% | -0.4% |
  | **`make pgo`** | -3.6% | -2.2% | -4.2% |
  | `make pgo MARCH=native` | -3.6% | -1.8% | -4.1% |
  | `make pgo MARCH=native`, both with `LUA_JIT=0` | | -6.0% | -6.3% |
  | link-time optimization, which the default build has (against `LTO=0`) | -2.7% | -3.2% | -5.2% |

  On 40 everyday programs (text, data structures, application logic, small languages), not trained on: **`make pgo` -11.0%**. They spend two thirds of their time in Lua's C functions.

  - So the profile gives all of it and `-march=native` nothing (i9-14900K); alone, it makes the interpreter up to 24% slower on some programs.
  - Compiled code is the same: stencils are never instrumented and stay x86-64.
  - Results are stock's. A profile would change which NaN `fmod` and `%` give for two NaNs, so there is one `fmod` without a profile (`lfmod.c`). With `JIT=0` as well, the sign of `nan + nan` may differ.
  - No two of these binaries are equal: the counts depend on hash seeds and addresses.
- **Machines**: one header, `ljit_<machine>.h` (the interface is described at the top of `ljit_x86_64.h`), one file of the generator, `ljitgen_<machine>.lua`, and a few flags in the makefile. Both tiers run on each of the three. Everything else gets the plain interpreter.
  - arm64 and riscv64 (rv64gc, lp64d) were tested under qemu only. Speed, caches of several cores and other page sizes need real hardware: `testes-jit/hw.sh pack ARCH` here, then `./hw.sh run` there.
  - `make CC=clang` builds the JIT on Linux for amd64 and arm64 (tested: clang 23 and 24), about 5% slower than GCC's. Another compiler in the same tree rebuilds everything. icx, and clang on riscv64, build the interpreter.
  - `make CC=x86_64-w64-mingw32-gcc HOSTCC=gcc` builds `lua.exe` for 64-bit Windows, tested only under wine (`testes-jit/port.sh windows`). An error runs no C++ destructors or SEH handlers in the C functions it leaves, and exceptions cannot cross compiled code.
  - macOS has the interpreter; the JIT's parts for it, never run, are on branch `port/macos`.
  - What the JIT needs from the system is in `ljit_os.h`.
  - Cross build: `make CC=riscv64-linux-gnu-gcc HOSTCC=gcc AR="riscv64-linux-gnu-gcc-ar rc" RANLIB=riscv64-linux-gnu-gcc-ranlib` (arm64: `aarch64-linux-gnu-`). Test: `testes-jit/port.sh arm64` or `riscv64`, about 5 minutes.
  - arm64 stencils avoid two errata of the Cortex-A53 (`ljitgen` refuses the sequence of 843419) and never use x18.

Rules for changes in tier 2:

- Every way into region code passes `tr_room`, which looks whether the inlined functions still exist (`emitentry`). A function that inlines only itself needs no such look, since it runs.
- A builtin compiled inside a region must not write a table or run a collection, a store of a number must only replace a number, and a stencil that resizes an array without leaving the region must call `nofacts`. The self-check does not notice a violation.
- A virtual table is in the state of its slots only. An instruction that is new to regions gets virtual tables made for it (`realargs`), if `reads` knows its operands. A slot that a closure may have (`captured`) or a debugger can name (`locals`) is never dead.
- Whatever chooses the next pc of an instruction must decide the same in the passes MARK and EMIT. Facts may be lost between them: see `lowself`.
- Compare a removal on the small loops too (`bench/loops.sh`): the large programs do not show what ordinary loops lose.

## Difference from stock Lua

`git diff master` over Lua's own files: +185 lines in 13 C files and headers, none removed or changed; the most in `lvm.c` (+87: entry, return and back-edge hooks). And `makefile` (+239 / -9) and `.gitignore`. With `LUA_USE_JIT` undefined the `.c` files give the same tokens as stock, except for one GCC attribute on `luaV_execute` and four statements in `ldo.c` for `coyield` (`ljit_r_call.c`), which do nothing then.

Known differences in behaviour. All are harmless for ordinary programs; every new one must be added here.

*Memory and the collector*

- `collectgarbage("count")` is 16 bytes higher per function prototype, in every mode, and does not count the JIT's own memory (20,000 hot functions made by `load`: 126 MB resident, 45 MB in stock).
- `string.format` with `%s` makes its result before the collection step that is due, not after it.
- `string.format` and `table.concat` do not create the string of each number they put into the result, nor `string.format` the buffer object (a userdata) that stock creates for a `%f` behind other text. So `collectgarbage("count")` grows less.
- A table that nothing needs as a table is not created (`ljit_r_virt.h`): it does not count in `collectgarbage("count")`, starts no collection, and no finalizer runs there.
- So collections come at slightly other moments. What depends on them can differ: when a finalizer runs, dead stack slots seen by `debug.getlocal`, and which message a second stack overflow inside an error handler gives.
- `debug.getlocal` may show other values in dead `(temporary)` slots, those that no variable or pending expression owns: a region does not run an `__index` function again when it knows the method, so the slots where stock would have left that function, the object, the key and the method keep what they had; and `math.floor(x / y)` of integers never computes the quotient, so the slot of the argument shows the result. Live variables and temporaries always match.
- The same after a test `type(x) == "name"`: a region does not call `type`, so the name is not left in the dead slot. And a table that is not created is not left in dead slots either, and `setmetatable` called for no result may leave the table where stock leaves the function.
- The same in a loop over `ipairs` and after it: a region does not call the iterator, so the dead `(temporary)` slots above the loop's variables do not get the copy of the iterator, the table and the index that stock leaves there. The variables and the `(for state)` slots always match.
- More generally, a region does not store a value that nothing reads again (`vdrop` in `ljit_r_virt.h`), so `debug.getlocal` may show an older value in any dead `(temporary)` slot. A collection that runs inside a metamethod or a hook, or a step of the collector in the region, marks the whole frame: an object that only such a slot refers to can die earlier or later than in stock. (A freed object is never there: each collection marks or clears every slot before it frees anything. And at a call in Lua code, `collectgarbage()` too, what lies below the call is stored.) In functions without debug information, where every slot is a `(temporary)`, regions store as before.
- A constructor with constant keys starts from a prepared table that has all its keys, without values. When a hook starts in the middle of it, the interpreter goes on with that table, so a field whose value is nil keeps a free node, and after later insertions `pairs` may give another order than in stock.
- After "not enough memory" at a table constructor, a traceback names the right line; stock names an earlier one.

*Hooks*

- A hook installed asynchronously (from a signal handler) may be noticed a few instructions late, never early. Hooks set with `debug.sethook` match stock exactly.

*Limits*

- The `lua` executable's allocator must not be called from a second thread.
- A nesting level Lua to C to Lua needs 40-120 bytes more C stack.
- Each state reserves 32 MB of addresses near the executable. There is room for about 120 states (60 without PIE); others run in the interpreter until one is closed.
- A state holds at most 24 MB of compiled code. Functions compiled later stay in the interpreter. A function with thousands of loops gets tier 2 only for the first ones that get hot.
- If a process gives up the right to make memory executable after the first compilation (`PR_SET_MDWE`, a seccomp filter on `mprotect`), the next compilation can crash it. Given up earlier, the JIT stays off.
- The JIT needs 64-bit integers and doubles; `LUA_32BITS` needs `JIT=0`.

*Machines*

- arm64 and riscv64: a function with more than about 1 MB of machine code (some thousands of instructions) stays in the interpreter; on riscv64 also one with more than 127 registers.
- arm64: where `malloc` returns pointers with a tag in the top byte (Android, HWASan, MTE), nothing is compiled.
- arm64: a state that goes to another thread without a system call could in theory run stale code on the new CPU after code memory was reused (`testes-jit/icstress.c` tests it on hardware).
- riscv64: a sandbox that refuses the system call for flushing instruction caches after the JIT has started is not noticed.
- arm64: with two NaNs, `+` and `*` return the first, as on amd64; stock built by GCC 16 for arm64 returns the second. Only the sign that `-(0/0) + 0/0` prints can differ.

Bugs of stock Lua 5.5 are the same here: they are reported upstream, not fixed in this tree.

## Correctness

`testes-jit/check.sh` (about 3 minutes on 16 CPUs) and `check.sh --full` (10 to 15). The full check has:

- the upstream suite with everything compiled, with an exit after every instruction and with the JIT off, also with assertions, sanitizers and a stack that moves at every chance;
- 388 Lua programs compared with stock Lua (`testes-jit/run.sh`: 336 cases of the JIT, and a suite of 52 files with 15 libraries of other authors), without the JIT, with tier 1 only and with both tiers; the suite and the cases of that time ran 96% of the lines of stock's C code;
- about 38,000 generated programs from twenty-eight generators, 8,000 of them without debug information;
- mutation testing: each of the 374 guards and decisions is removed once, and a test must notice (four are known: they cannot matter on amd64, or only the self-check sees them);
- a self-check of the region compiler against a second model of registers and slots;
- checks of regions that fail on purpose (`LUA_JIT_FORCE`, test builds only), so that exits are taken which a program hardly ever takes;
- a verifier of the machine code against what GCC produced.

Independent reviewers found what these checks had passed, each time after a large change: six bugs in the region compiler, a crash after a hook had yielded, a call into a freed function, a loop counter changed to a float by `debug.setlocal`. All are fixed and have a case. **A large change needs such a review.**

Four reviewers looked at the final code, three of them only at mixtures of subsystems: collector, barriers, closures and finalizers; coroutines, to-be-closed variables, errors and the stack; hooks and the debug library. About 100,000 more programs: no wrong result. Their generators (`gc`, `coro`, `hook`) are part of the check. 400,000 programs of the eight older generators passed too.

Final verification on amd64 (2026-12-22), no fault of the JIT found:

- 400,000 programs of eight generators against stock Lua.
- 101,500 of eleven generators with the cost rule off (`TR_MINGAIN 0`), so that nearly every loop becomes a region.
- 21,700 under the address sanitizer with assertions.
- 8,750 with a stack that moves at every chance, against the same build with the JIT off.

What these runs reported was stock's own: bug 2 of `LUA_BUGS.md` (an assertion about open upvalues in the generational mode, in about 1 of 40 programs of `reg` in builds with assertions, with the JIT off too), `debug.setlocal` on the state of a numeric loop, and programs over the time limit.

Not done: direct tests of the allocator at the borders of its size classes.

## What was tried and left out

| idea | result |
|:---|:---|
| pure lazy block versioning | registers chosen block by block cost known numeric programs 19% (mandelbrot 91%); whole-region registers with versions were built instead |
| a tier with facts but values in memory ("tier S") | +1% for 2,300 lines |
| a cache for `obj:method()` | nothing on unseen programs; 323 lines, and replacing a method gets slow |
| passing results to the next instruction in a register | regions do its work |
| cheaper calls and returns | at most 1% |
| not storing registers whose slot no code reads again | cycles -1.1% on the 40, -1.2% on bench/programs, -1.0% on unseen2 (instructions -1.1, -1.1, -2.0%), but short runs +1.6 to 2.3%, sha256 +5%, minivm +7%; about 240 lines. Branch `land/numeric4`. Objects have to be stored all the same, or they are collected earlier than in stock; that is what minivm pays |
| native recursion, call inlining for one program each | removed: helped fib and spectralnorm only |
| edits to Lua's string library | about 4% on two programs; too far from upstream |
| inlining functions that set an upvalue | instructions -0.6% on the 40 numeric programs, -0.2% on bench/programs, -2.4% on unseen2, but cycles -0.1, -0.1 and -1.0%, short runs +2 to 3%, synth_tune +7.5% cycles with 5.6% fewer instructions: its region grows from 20 to 94 KB. Prototype of 64 lines, branch `study/setupval`. To try again only with a limit on the size of a region after its paths are split |
| a pattern matcher of our own for `find`, `match`, `gmatch`, `gsub` | cycles of everyday programs -12%, some halved; left out by the owner's decision (2026-12-23): Lua's own code is to be used. Without any change of `lstrlib.c` it takes 550 lines. `make pgo` gets part of the gain from Lua's own matcher |
| operators in Lua without virtual tables | benchmarks +0.1%, general programs 0: the time is in the objects they create. They came in with those (2026-12-24) |
| virtual tables: learning types from other guards of the same version, guesses from types nearby, and sibling fields | each helped one program (raytrace or solar_system_leapfrog, 1 to 4%): out |
| virtual tables: reads in loops behind the constructor count as often as the loops may turn | tables that get real late stayed virtual: job_scheduler +5% instead of +1.4%, solar_system_leapfrog -35% instead of -42% |
| virtual tables: regions wait longer the larger they are | richards, peak_fit and matrixlib slower |

What each remaining mechanism is worth, in % more cycles over 42 programs without it: versions by type 18, class lookup 7, table pointers in registers 6, caches for string keys 6, field access in regions 4, inlining 3, function bodies 3, inline `FORPREP` 3, loop nests 2, upvalues in registers 2; the others below 2.

Small mechanisms that matter to one program each, kept for now: second cache way (eventsim 8-10%), inline varargs (closures 10%), inline tail call (scriptlang 6%), self-call path (fib 3%), upvalues of inlined closures (sunclock 10%).

## Handover (2026-12-23)

The optimization round is closed; no optimization is half done in `jit`. The goal is not reached: about 0.70x LuaJIT on the 32 benchmarks, 0.8x on numeric and 1.0x on everyday programs. The tables at the top are from before the last merges, which gave 2.5% on 40 everyday programs and 6.5% on sha256.

**Branches.** `jit`: the work. `jit-condensed`: the same tree in a few commits by topic. Kept because this report refers to them: `land/numeric2`, `land/numeric4`, `study/setupval`, `study/peel`, `study/alloc`, `study/causes`, `study/causes2`, `proto/num-int-forprep`, `port/macos`. Nothing has been pushed.

**Not in the repository**, in the git-ignored folder `.claude/` of the owner's checkout: the program sets `corpus` (40 numeric), `corpus2` (40 everyday), `unseen`, `unseen2` (8 each, read by now), and `unseen3`, `unseen4` (20 each, **not to be opened by anybody who works on the JIT, only timed**); `backups/`. To time a set: `BENCH_DIR=/path/to/set bench/quick.sh OLD NEW`.

**Tested on the code of this round:** each part by quick checks and a review of its own; all 374 mutation points after the clean-up (370 caught, 4 known); a short review of how the parts work together (amd64 with GCC only; no fault). New: test mode `force` (`LUA_JIT_FORCE`, `ljit_r_force.h`), in which checks of regions fail on purpose; it found one inconsistency that could not give a wrong result, fixed.

**Not done, first things to do:**

1. The final code passed `check.sh` (42 steps), `CC=clang check.sh --light` and `port.sh --quick` for arm64, riscv64 and Windows. Never run on this round's code: `check.sh --full`, the full ports, clang in full.
2. Deep adversarial reviews of the whole engine, one area each. Suggested by the last reviewer: links between versions together with inlined functions (`TRGuard.to`, `tr_room`, freed Protos; they rest on an argument in the comment of `emitentry`); `luaJ_libcall` (`ljit_r_lib.c`), which copies library functions by hand; a refused change of page protection in `luaJ_t2_unprobe`; the scratch register rule on arm64 and riscv64, which only `scratchcheck.sh` checks.
3. A stress mode that gives regions up at random: real give-ups take 1024 failures, so tests seldom reach them. All cases passed once in such a build.
4. `soak.sh` with new seeds on idle CPUs, also `--strip` and mode `force`.
5. Final timings of the round: `bench/run.sh`, both sets of 40, `unseen3` and `unseen4`; then the tables at the top.

**Known small faults, not of the engine:** `fuzz.sh` fails when every seed of a run is RARE (`--gen zero --seeds 1373..1373 --stock --mode thr0,r1,r3`), so `soak.sh` can report a harmless seed; `mutate.sh` uses 8 of the 28 generators; mode `force` sets a hook count of 1 in builds with assertions, because larger ones fail an assertion about `L->top` that is not understood yet; about 30 small stencils are never emitted (`t2_imov_d_d`, `t2_fmov_d_d`, `t2_iop_*_5_5`, `t2_icmp_*_5_5`, `t2_ldi_5`, `t2_ldt_5`).

## Next

Written for somebody who starts fresh. The goal is at least 1.0x LuaJIT on numeric and on everyday programs, each on its own. Read "Goal and rules" above and `testes-jit/README.md` ("What to run when") first.

**How a step is done.** A branch and a prototype; an upper bound by counting before the code; instructions first, then cycles in paired rounds (`bench/quick.sh OLD NEW`) on the 32 benchmarks and on at least 40 other programs, half of them everyday ones; mutation points; `check.sh`; a review by somebody who did not write it, about assumptions and not a repeat of the tests. Reviews found wrong results that every test had missed, several times. Drop what gains less than its limit below, or slows a program by more than 2% without a general remedy. Judge what carries over by at least 20 programs that nobody has read.

**A. Objects, methods, calls** (agreed with the owner: at most 2000 engine lines for all; each step has to earn its size). The estimates come from an outside study of 50 programs (2026-12-23); what is marked "measured" was repeated on this engine. A guess for all of A is 3 to 6%.

| # | step | evidence | lines | stop if |
|---:|:---|:---|---:|:---|
| 1 | Methods and fields found in a parent class without C: `t_getstr` (`ljit_s_table.c`) goes through one `__index` table, then calls `luaJ_mmget`; the region compiler already guesses through three | measured, instructions per turn: own class 45, parent 534, grandparent 515 (tier 1: 176, 450, 501); a game loop with one level of inheritance takes 85 ms, with the parent's methods copied into the classes 41, LuaJIT 15 | 40-80 | not under 100 instructions per turn |
| 2 | Regions that recover. The slow path of an instruction (`EX_SLOW`) leaves the region, is not counted and never leads to another version, so the rest of each turn runs in tier 1. Count these exits; when one is taken in most turns, compile a version in which that instruction is a bridge. The same place should cure the loops below that do not come back | measured: 16 of 40 everyday programs leave their regions over 30 times per 1000 region instructions (metro_network 192, school_places 149), mostly this way, for absent items, `#t`, `==` | 100-250 | everyday programs gain under 1%, or numeric ones lose |
| 3 | Several results returned without C; a function called from C (`pcall`, comparators of `sort`, callbacks) enters its region: `luaJ_run` jumps past the prologue that holds the probe | measured: two results 188 instructions per call, `pcall` 709, the same with and without tier 2; a prototype of 20 lines gave motor_tuning -11% and calendar -7% instructions | 30-80 | under 0.5% |
| 4 | Constructors with constant keys copy a prepared node part, without changing `ltable.c`; order of `pairs`, sizes and memory accounting as in stock | a table of three fields costs 450 to 520 instructions from creation to freeing; `NEWTABLE` with its C is 4 to 6% of the time | 100-200 | under 15% fewer instructions per table |
| 5 | Inlining of functions with several results, with tail calls, and of several callees at one place | several callees: at most 2% on the 40 numeric programs; the other two about 0.3 to 0.4% of the time each | 150-400 | under 0.5% per step |

**B. Temporary objects that are never created: done** (2026-12-24, `jit-next`; design and counts in the commit messages). Instructions: raytrace -27%, solar_system_leapfrog -43%, accfield -39%, twofun -17%; 32 benchmarks -0.9%, 18 general programs -2.9%, 59 small loops -1.1%. Programs with a vector class never need 76 to 90% of their tables, others 1 to 30%. Losses: link +2.5% (a loop of nothing but stores of objects: the write barrier in line, which gives solar_system_leapfrog 5% and raytrace 1.5%), option_book_pricing +1.6%, edge_detect_label +1.2%. Since then also objects that a variable takes from one turn of a loop to the next, like the sum in `acc = acc + d * k` (`homefor`): solar_system_leapfrog -42% instructions, customer_segments -2.6%, 32 benchmarks -0.1%, 18 general programs -3.2%. Not done: objects of more than 8 fields, or in loops with `pairs`.

**C. Numeric loops.** The bound that was asked for here is measured (2026-12-24). Loaded values used again (branch `study/peel`) on an engine with 7 instead of 5 integer registers: +0.9% instructions on 22 numeric programs, +1.1% on 18 general ones, -1.8% on small loops; even with every loss avoided about -1%. So it was not the registers alone that stopped it, and it stays out. What did gain are the registers themselves (-2.0% on the numeric ones) and code without copies between them (another -6.7%): "Rounds up to now".

**Smaller, or only for predictable behaviour:** loops that do not come back (table below), closure iterators in generic `for` (287 instructions per item), exact number formatting (8 to 10 times faster `tostring` of floats, but beside Lua's `lobject.c`: the owner decides), runs on real arm64 and riscv64 machines (`testes-jit/hw.sh`), macOS (branch `port/macos`, never run).

**Not to be proposed again** without a new reason: a pattern matcher or table code of our own (owner's decision: Lua's algorithms and files stay; the string hash is the one exception, allowed on 2026-12-24: `luaS_hash` reads 8 bytes at a time (`ljit_hash.h`, 4 lines in `lstring.c`), since the letter-by-letter hash made lookups by string wait), and the table "What was tried and left out".

### What is known about the gap

LuaJIT with one of its own optimizations switched off, on the 40 programs: without loop unrolling 1.24 times slower, without forwarding of loads 1.18, without allocation sinking 1.03, without removal of bounds checks 1.02, all together 1.36.

**Tried and dropped** (2026-12-23, branch `study/peel`, prototypes): using a loaded value again instead of loading it a second time, with the first iterations that loops have. An instrumented interpreter gave the bound: 6.6 to 10.7% of the instructions on the 40 are such repeats. Reached: instructions -2.9% on the 40 (-1.1% on the half that the idea was not derived from), cycles -1.5%, short runs +5%, about 450 lines; huckel_orbitals -32%, house_prices -14%, but peak_fit +10 to +14%, lu +9%. Address and size of arrays in registers: -0.7% instructions, +1% cycles. First iterations for more loops: nothing. Arithmetic that is the same in every turn: 1.1% of the instructions, not tried.

What stopped it is the register allocator: a variable has one register for the whole region or none, and there were five for integers (seven since 2026-12-24). It is what also limits lu, fft, nbody and sha256 (spills and moves are 20 to 25% of their instructions). Measured (branch `study/alloc`): 4.6% of the instructions on the 40 exist because a value has no register. Colours per innermost loop would save at most 1.6%, live ranges split anywhere 1.8%, because in 60% of the loop turns there are too few integer registers whatever one does; one register less costs 2.7%. A larger item is not registers at all: 5.9% are loads, stores and checks around generic code inside regions.

**The tool** that counts where cycles go, by instruction and cause, on the present engine: `bench/causes.sh` on branch `study/causes2` (a profiling build; its changes of the engine are not in `jit`).

### Rounds up to now

- **Done** (2026-12-24): seven registers for integers instead of five (r13, which held `ci`, and r9; an eighth gave little and larger code), float operations with three operands, loads and stores of floats straight from and to their register. 22 numeric programs: instructions -8.0% (mandelbrot -27, lu -19, sor -17), cycles -3.3% (sha256 -13, lu, sparse and matrixlib -11); the copies saved were cheap ones. Everyday programs: the same time.
- **Done** (2026-12-24): values that live in few places get their registers first (weight times 16 / places, below 16 places), a value without a register borrows a free one up to its last use on a straight way, the result of an instruction may take the register of an operand that is read there for the last time, and results of library functions are stored above the call only where something reads them. Instructions: bench/programs -0.8% (nbody -13, fft -6, sha256 +2), general programs -0.3%, 17 new ones -0.9% (align -6). Tried with it and dropped: one register for a value in an inner loop and none outside, also by sending values that the loop does not use to memory (0 to +0.2%, road_network_routing +9.6%): in the hot loops there are really too few registers.
- **Done** (2026-12-23): a write counts twice, not once, in the choice of the values that get registers. One line; sha256 -7.5% instructions and -6.4% cycles, the averages of all sets within 0.4%, no program over +2%. (Tried with the factor 3 instead of 2: matrixlib +13%, finch +9%.)
- **Done** (2026-12-23): the scratch register for integers is one of its own (r11 on x86-64, x15 on arm64, t6 on riscv64, an argument with clang), not one of those for values. Instructions, median of 5: the 40 -1.3%, bench/programs -1.0%, unseen2 -2.5% (finch -10, bigint -8, sandpile -7, edit_distance -6), no program over +2%; cycles (one run) -1.2%, -0.8%, -2.0%.

**Causes counted over 40 numeric programs** (2026-12-23; four authors who do not know the JIT, ten programs each; branch `study/causes`, tool `bench/causes.sh`). JIT against LuaJIT by wall time: all 0.72, science and engineering 0.46, games/graphics/audio 0.93, statistics/finance/data 0.73, integers and algorithms 0.86. Our own numeric programs are written differently from theirs: `math.f(...)` through the global is in 33 of the 40 and in 6 of our 17, `ipairs` in 31 and 3, index 0 in 18 and 3.

| prototype (cycles, geomean) | the 40 | our 17 numeric | other 15 | lines | risk |
|:---|---:|---:|---:|---:|:---|
| `ipairs` loops in regions, with a first iteration of their own | -3.7% | -2.2% | -0.4% | 235 | medium |
| the function `math.f` known once per path | -2.5% | -0.1% | -0.1% | 106 | low to medium |
| items in the hash part (index 0, negative); a failed check learns at once | -1.4% | -1.4% | +0.3% | 80 | low |
| a faster region compiler | -0.6% | -0.2% | -0.2% | 61 | low |
| `==` of objects without `__eq`; type of an inlined function's upvalue; open calls `f(x, g(y))` inlined (option_tree -65%, else few) | -3.2% | 0 | -0.6% | 42 | low to medium |
| `math.max(x, 0)` of a float and an integer; inlined functions that set upvalues or give several results | -1.1% | +0.1% | 0 | 117 | medium |
| all together | -11.3% | -3.5% | -1.9% | about 640 | |

They are prototypes: right on all programs and the Lua tests, but without self-check, mutation points, cases and ports. Not built: rows of 2-D arrays kept over an inner loop (bound 2%, 250-400 lines, high risk), floats that are sometimes integers (bound 2%, 250 lines, high risk). Estimated limit of this design on the 40: about 0.86 of LuaJIT; what remains is mostly loop unrolling and forwarding of loads, which need traces.

Before that, ideas 1 to 4 of a study of 8 programs: 1 to 3 (float `%`, calls of builtins, array pointers; 151 lines) are in: grove -51%, dune -18%, lu -18%, amber -17%, ember -9%, matmul -8%, cedar -7%, but -0.4% on 8 programs that nobody has read, which is why causes were counted. Idea 4 (a stored float carried to the next turn, sor -33%, 130 lines, branch `land/numeric2`) helps sor only and was left out. Still open from there:

| # | idea | gain in cycles | lines | risk |
|---:|:---|:---|---:|:---|
| 7 | (done) tables that do not escape are never created; the owner allows `collectgarbage("count")` and the time of collections to differ | raytrace about -30%, heron at most -27% | 450-600 | highest |

Further: values that are sometimes integer, sometimes float (cedar at most -22%), range checks for strided loops (fft at most -15%), closures of generic `for` inlined (array3d at most -20%).

**Loops that do not come back.** `testes-jit/recover.sh` changes once what a compiled loop assumes. Most kinds recover: tables that grow, other types, other objects. These do not; the loop stays in tier 1 or leaves its region at every turn from then on. Instructions per turn before and long after:

| what changes | before | after |
|:---|---:|---:|
| object with another `__index` function for a while, then the old one | 27 | 379 |
| library function replaced for a while, called in inlined functions | 63 | 268 (191 before round 3) |
| method of the class, or the object's class for a while | 53 | 137 to 151 |
| global Lua function replaced, for good or for a while | 54 | 112 to 120 |
| global number that is a string for a while | 45 | 64 |

The cause is the same in all: the version for the new thing becomes the entry of the region, and versions only get less typed, so what is known to fail is not tried again. Milder, in regions but slower: a field's object of another layout for a while (17 to 56), an upvalue's type for a while (14 to 37), another `ipairs` for a while (96 to 157).

- **Done** (2026-12-23, calls of C functions, 132 lines, one of them in `lbaselib.c`): loops over `pairs` call `next` without a C call frame, a few short strings are joined in one step, C functions are called without `luaD_precall`. The 40 everyday programs: instructions -2.1%, cycles -2.5% (about -2.1% without html_templates, whose -15% varies between runs; street_autocomplete -18, undohistory -10, querybuilder -10, shop_queries -8, json_documents -6); the 40 numeric ones: instructions +0.2%, cycles 0. A join with a number, `a .. b .. i`, costs 8% more instructions in a loop of nothing else; testing the operands first helped that loop and no program.
- **Done** (2026-12-23, round 3 part A, 113 lines and 17 in the self-check): a C function of a global table, `math.floor`, is looked up once per path (`fuselib`), and the region compiler keeps its guesses. Cycles: the 40 -2.6% (patrol_path -11, asteroid_ephemeris -12, calendar -16), numeric -1.4%, other -0.4%, short runs -4% and -3%.
- **Done** (2026-12-23, round 3 part B, 209 lines and 44 in the self-check): loops over `ipairs` in regions. Cycles: the 40 -2.6% (terrain_erosion -24, stiff_kinetics -21, neuralnet -20, customer_segments -16), numeric -2.1%, other +0.3%; short runs +1 to 2% (more to compile); patrol_path +5%, the same instructions with more mispredicted branches in another loop.
- **Done** (2026-12-23, round 3 part C; with part D 115 lines and 9 in the self-check): items in the hash part (index 0 and below, arrays filled backwards) are read and written in regions with their type. Cycles: the 40 -0.7% (wall_heat -14, imagefilter -13, demand_forecast -10), numeric -0.3%, other -0.1%. Learning the type of an item from the first failed check was tried and left out: a loop that meets one odd item stayed slower for good.
- **Done** (2026-12-23, round 3 part D): `math.min` and `max` of a float and an integer; `==` of objects without `__eq`; an upvalue of an inlined function that changes its type; functions with one result inlined in open calls, `f(x, g(y))`. Cycles: the 40 -3.2% (option_tree -63, fish_school -13, bridge_rectifier -9, matrixlib -6), numeric -0.9%. Parts C and D together: the 40 -3.9%, numeric -1.5%, other -0.6%, short runs -2.8% and -0.8%; eight_puzzle +3%, which appends to small arrays.
- **Done** (2026-12-22, ideas 1 to 3 of the study): compares of a float with an integer, arithmetic with constants, `math.min`, `max` and `ceil`, and bit operations with a float operand, all in registers. Cycles: all 64 programs -1.4%, sealed -1.2%, validation -1.1%, fresh -1.5%; lcs -15%, montecarlo -13%, mandelbrot -12%, base64 -6%, imagefilter -6%; the 58 small loops -14%.
- **Done** (2026-12-22, ideas 4, 7 and 8 together, 664 lines): metamethods without C, `__index` functions inlined, methods as facts, exits at code that never ran. Cycles: matrixlib -85% (0.04 to 0.28 of LuaJIT), towers -18%, raytrace -5%, minivm -5%, sealed cloth -8%; validation -1.5%, sealed and fresh 0. Knowing the method after the first call is worth a factor of 2 on matrixlib and a third on loops with several calls on one object. Three independent reviews: the first two found a wrong result each, both from looking up the source of a copy before other slots were killed; `copyslot` is now the only place that makes copies.
- **Done** (2026-12-23, numeric round, 501 lines and 150 in the self-check): `assert`, `exp`, `sin` and others, and `^`, called inside regions (not `math.fmod`: stock has GCC's inline code, which gives other NaNs than libm's); globals in inlined functions; a table that grows after compiling gives the next version its new nodes; float indices converted in line; `a[i+c]` as one access, and no check for a store into an item just read; shifts by constants in one instruction; loops with their count in the slot; field check and load in one stencil. Cycles: array3d -47%, fft -43%, sha256 -38%, montecarlo -5%, nbody -5%; numeric -10%, other 0, small loops -9%; unseen -3%, one of them (cedar) +2 to 3%. Three independent reviews: no wrong result; one lasting slowdown (globals defined after compiling), fixed.
- Tried in that round and left out: block check of tags for `i-1` and `i+1` (-14% instructions, +2% cycles on sor), arithmetic with a slot as operand (bigint -6% instructions, 0 cycles), inlining larger functions (bounce -2%, gamelogic +7%), storing dead temporaries early (mandelbrot +54%), FORPREP of three known integers (fannkuch -3%, 60 lines, branch `proto/num-int-forprep`).
- **Done** (2026-12-24, recursive functions, 184 lines and 25 in the self-check): beginnings inlined, cheaper real calls, as above. Instructions: fib -33%, binarytrees -9%; 8 recursive programs it was made with -11%, 8 others -6%, everyday programs 0. Real calls from the middle of inlined code were tried and left out (these programs 2 to 5% more cycles, from pushing and popping frames).
- Not worth it: arguments in registers between functions (fib only), lighter call frames (1%), values of loads as facts (0 on programs, 250-400 lines), checking a receiver's class once per path (a sound form keeps a third).

Open decision: whether the allocator stays single-threaded by default, gets a lock, or becomes optional.
