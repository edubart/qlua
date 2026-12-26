# JIT report

A copy-and-patch method JIT for Lua 5.5 on 64-bit little-endian machines: Linux on amd64, arm64 and riscv64, and Windows on amd64, built with GCC or, on amd64 and arm64 Linux, clang. No tracing, no assembler at run time, no library dependencies.

## Where it stands (2026-12-26, branch `jit-next3`)

Speed against LuaJIT 2.1: geomeans of wall time, above 1 means faster. A cloud machine with 4 CPUs (clock corrected), plain `make`. The last two columns ran in the same rounds, the first one a day before. The means move by 2 to 4% from run to run.

| programs | start, b3c5975 (2026-12-23) | `jit-next2`, ccf9ce64 | **`jit-next3`, 79f4c174** |
|:---|---:|---:|---:|
| `bench/programs`, numeric (19) | 0.69 | 1.13 | **1.37** |
| `bench/programs`, other (13) | 0.67 | 1.10 | **1.19** |
| `bench/more`, numeric (19) | 0.77 | 1.10 | **1.29** |
| `bench/more`, other (13) | 1.05 | 1.47 | **1.50** |
| `bench/apps`, numeric (9) | 0.73 | 0.98 | **1.23** |
| `bench/apps`, other (26) | 0.91 | 1.45 | **1.45** |
| `bench/judge`, numeric (12) | 0.80 | 1.36 | **1.59** |
| `bench/judge`, other (12) | 0.88 | 1.52 | **1.47** |
| `bench/exam`, numeric (10) | 0.74 | 1.17 | **1.34** |
| `bench/exam`, other (10) | 0.87 | 1.54 | **1.50** |
| faster than LuaJIT, of 178 programs | 54 | 134 | **151** |

So the goal, 1.0x LuaJIT, is reached on each of the sets, but not on every program. The 178 programs are these and 35 more, which are not in the tree (18 at 1.55 and 17 at 1.46). All print the same as stock Lua.

`jit-next2` has the optimizer of the first two rounds, `jit-next3` another one (below) in its place. Over the 178 programs it takes 0.91 of `jit-next2`'s time, and 0.99 of the time of 33893f3b, the state before the last simplifications. These changes of the JIT's code came after the measured state and were not timed as a whole: operators between an object and nil stay in the region (e7e3f0a4), a check at the start of counted loops went (2f8eddce), and fields stored again after a collection take the node that stock gives them (7df09020), compiled code goes on where the stack moved in a function that it called (f9563d44), an inlined function's upvalues are read after the check which function it is (3feed500), and those for `lua-bint` (df25e517 to 86aec184), with which 138 programs take 0.4% fewer instructions on average. The portability changes and db65a28a leave the instruction counts of 144 programs level.

| time of `jit-next3` against `jit-next2` | known programs | programs that nobody read while working on the JIT |
|:---|---:|---:|
| numeric (69 and 12) | 0.84 | 0.81 |
| everyday (92 and 12) | 0.97 | **1.05** |
| written later, of both kinds (17) | 0.87 | |

So on everyday programs that it was not tuned on, `jit-next3` is about 5% slower than `jit-next2` (1.54 against 1.61 times LuaJIT's speed; numeric 1.14 against 0.93). With 12 programs that is uncertain by about 2%, but three measurements agree. Known programs that take over 10% longer than on `jit-next2`: order_validation (1.26), pagerank (1.21), session_caches (1.19), json_roundtrip and deployment_tinyyaml (1.15), orders_lunajson (1.14), timesheet_date (1.13), save_game, little_lisp, havlak and markdown_html (1.12), regex_automata (1.11).

Not measured again since 2026-12-23: the i9-14900K, and peak memory (then 1.4 times stock's, 1.2 times LuaJIT's). `bench/run.sh` gives the tables per program (`bench/results/`).

- **Size**: 22,437 lines in `ljit*.c` and `ljit*.h`, without the generated `ljit_stencils.h` and what only test builds contain (`ljit_v_test.c`, `ljit_r_mutate.c`). Lua's core has 22,564, `jit-next2` 23,724, and this branch had 32,200 while it held both region compilers (82faec23). The limit is twice Lua's core, 45,128. The generator has 1,384 lines of Lua more.
- **Compiling**: tier 1 compiles a function after 64 calls or loop turns, tier 2 a loop or function after 1024 more. A region gets a new version when one check has failed once for each 512 bytes of its code, twice as often with each version before it, 32 times at least, and in one of 32 entries (`worthwhile` in `ljit_v_learn.c`).

## Goal and rules

- Beat LuaJIT on a broad set of programs, with Lua 5.5; the work goes on until that is true. Fast numeric code in general (nbody, mandelbrot, matmul, bigint) is a goal of its own.
- Correctness, then efficiency, then simplicity. Between two solutions that do about equally well, the simpler one wins.
- Machine code comes from stencils compiled by GCC at build time; machine-specific code stays in few files, so that arm64 and riscv64 can follow.
- Every mechanism earns its size. General mechanisms are preferred, and a change needs a gain on programs it was not tuned on. Exceptions are the owner's decision.
- Behaviour equals stock Lua, with errors, hooks, the debug API and the collector. Every guard has a test that fails without it.
- Time and CPUs are limited: a test runs where its answer is worth the wait. Fast tests while writing, review beside the checks, new random programs on idle CPUs, everything on all machines at milestones (`testes-jit/README.md`).
- No tuning for single programs. After a large round, somebody who has not seen the JIT writes a few new programs; they are timed once.

## How it works

- **Tier 1** (`ljit.c`, `ljit_r_*.c`, `ljit_s_*.c`): every bytecode becomes a stencil; values stay on the Lua stack. Inline caches for string keys and classes, inline array access, common library functions without a C frame.
- **Tier 2** (`ljit_v.h`, whose head says what lies in which file, `ljit_v*.c`, `ljit_s_t2.c`, `ljit_s_tm.c`): compiles regions, that is loops, loop nests and function bodies, with any opcode.
  - The compiler has one table of numbered values, checks and stores (operations: `ljit_v_ops.h`). It goes once over the bytecode and makes each value by one function, which folds it, finds an equal one that was made before, or puts it before the outermost loop that changes nothing of it. Then it goes back over the table to see what is needed, gives registers, and writes the code.
  - What is known about a table (layout, types of fields and items) or a function is a check in the same table of values, so it is made once, and before loops where that is possible. It holds until a store changes the kind of memory that it read.
  - Every exit stores what changed and goes on in tier 1; many checks share one exit.
  - Lua functions are inlined, also through methods and metamethods. Some library functions have code of their own (table `vlib`); others are called without a C frame.
  - Tables that nothing needs as tables are not made (`ljit_v_obj.c`): their fields are values like others. An exit makes those that are still in use.
  - An instruction that has no operation runs its tier-1 stencil, and nothing is known after it: values stay in registers only from one such place to the next.
  - A check that keeps failing gives another version of the region, for the type seen. Only the place that failed gets less typed; this run goes on in tier 1.
- **Generator** (`ljitgen.lua`): turns GCC's object files into tables at build time and lays each stencil out again, hot path first.
- **Allocator**: the `lua` executable has its own (`lrpalloc.c`), single-threaded, written for Lua after rpmalloc. `liblua.a` keeps the C library's. `make RPMALLOC=0` builds without it.
- `make JIT=0` builds the plain interpreter.
- **CPUs**: on amd64 the default build (GCC, clang, Windows) needs x86-64-v3: AVX2, BMI1/2, LZCNT and MOVBE, as in Haswell (2013), Zen (2017) and newer. `make MARCH=x86-64` builds for every amd64. On an older CPU `lua` says so and stops; programs that link `liblua.a`, and builds with `RPMALLOC=0`, die of an illegal instruction there.
  - For the C code it gains nothing on an i9-14900K (+0.27% cycles on the 32 programs). The stencils of tier 2 use it: float arithmetic is `Fd = Fa op Fs`, the second operand a register, constant or slot, and typed loads go straight to their register. The executable has 3.1 MB; the generator makes their tables, so the start of `lua` got no slower.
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

  On 40 everyday programs (text, data structures, application logic, small languages), not trained on: **`make pgo` -11.0%**. They spend two thirds of their time in Lua's C functions. (Since then `make` got most of that by itself, by `ljit_inline.h` and the makefile's INLINE_O. On 2026-12-25, against a plain `make`, with an uncertainty of about 1.5%: 34 everyday programs -5%, 32 benchmarks -3%, 17 numeric ones 0%; without the JIT, 17 everyday programs -5%.)

  - So the profile gives all of it and `-march=native` nothing (i9-14900K); alone, it makes the interpreter up to 24% slower on some programs.
  - Compiled code is the same: stencils are never instrumented and stay x86-64.
  - Results are stock's. A profile would change which NaN `fmod` and `%` give for two NaNs, so there is one `fmod` without a profile (`lfmod.c`). With `JIT=0` as well, the sign of `nan + nan` may differ.
  - No two of these binaries are equal: the counts depend on hash seeds and addresses.
- **Machines**: one header, `ljit_<machine>.h` (the interface is described at the top of `ljit_x86_64.h`), one file of the generator, `ljitgen_<machine>.lua`, and a few flags in the makefile. Both tiers run on each of the three. Everything else gets the plain interpreter.
  - arm64 and riscv64 (rv64gc, lp64d) were tested under qemu only (2026-12-26, both tiers). Speed, caches of several cores and other page sizes need real hardware: `testes-jit/hw.sh pack ARCH` here, then `./hw.sh run` there.
  - `make CC=clang` builds the JIT on Linux for amd64 and arm64 (tested: clang 23), about 5% slower than GCC's when that was measured, before the present region compiler. Another compiler in the same tree rebuilds everything. icx, and clang on riscv64, build the interpreter.
  - `make CC=x86_64-w64-mingw32-gcc HOSTCC=gcc` builds `lua.exe` for 64-bit Windows, tested only under wine (`testes-jit/port.sh windows`). An error runs no C++ destructors or SEH handlers in the C functions it leaves, and exceptions cannot cross compiled code.
  - macOS has the interpreter; the JIT's parts for it, never run, are on branch `port/macos`.
  - What the JIT needs from the system is in `ljit_os.h`.
  - Cross build: `make CC=riscv64-linux-gnu-gcc HOSTCC=gcc AR="riscv64-linux-gnu-gcc-ar rc" RANLIB=riscv64-linux-gnu-gcc-ranlib` (arm64: `aarch64-linux-gnu-`). Test: `testes-jit/port.sh arm64` or `riscv64`, about 10 minutes on 6 CPUs.
  - arm64 stencils avoid two errata of the Cortex-A53 (`ljitgen` refuses the sequence of 843419) and never use x18.

Rules for changes in tier 2:

- An operation is one row in `ljit_v_ops.h`. Memory is in kinds of places (`VK_*` in `ljit_v.h`), each with a number that a store of that kind changes; a load is only used again while its number is the same. A kind that a new operation changes without saying so is taken for unchanged, and only wrong results show it.
- A decision that depends on a type or a value needs a check of it (`VDECIDED` marks a value whose type was a guess). The slots of the frame seen when compiling are a guess, not a fact.
- A template that makes an object or calls a metamethod needs all tables and strings in slots, since the collector does not see registers.
- A template must not do anything before the last check that sends it to tier 1, which runs the instruction again.
- `stencilrefs.lua` (part of `gate.sh`) fails for a template that nothing can ask for.
- With the run-time checks (`ljit_v_test.c`, build `check`) a region compares what it believes with the memory. They cost time and can hide a fault, so the release build runs the same tests.
- Compare a removal on the small loops too (`bench/loops.sh`): the large programs do not show what ordinary loops lose.

## Difference from stock Lua

`git diff master` over Lua's own files: +221 / -4 lines in 16 C files and headers; the most in `lvm.c` (+87: entry, return and back-edge hooks). And `makefile` (+264 / -10) and `.gitignore`. With `LUA_USE_JIT` undefined the `.c` files give the same tokens as stock, except for one GCC attribute on `luaV_execute` and four statements in `ldo.c` for `coyield` (`ljit_r_call.c`), which do nothing then.

Known differences in behaviour. All are harmless for ordinary programs; every new one must be added here.

*Memory and the collector*

- `collectgarbage("count")` is 16 bytes higher per function prototype, in every mode, and does not count the JIT's own memory (20,000 hot functions made by `load`: 126 MB resident, 45 MB in stock).
- `string.format` with `%s` makes its result before the collection step that is due, not after it.
- `string.format` and `table.concat` do not create the string of each number they put into the result, nor `string.format` the buffer object (a userdata) that stock creates for a `%f` behind other text. So `collectgarbage("count")` grows less.
- A table that nothing needs as a table is not created (`ljit_v_obj.c`): it does not count in `collectgarbage("count")`. Compiled code still starts collections for the tables it does not create (`tr_litter`), but later than stock, so finalizers run after more turns.
- So collections come at slightly other moments. What depends on them can differ: when a finalizer runs, dead stack slots seen by `debug.getlocal`, and which message a second stack overflow inside an error handler gives.
- `debug.getlocal` may show other values in dead `(temporary)` slots, those that no variable or pending expression owns: a region does not run an `__index` function again when it knows the method, so the slots where stock would have left that function, the object, the key and the method keep what they had; and `math.floor(x / y)` of integers never computes the quotient, so the slot of the argument shows the result. Live variables and temporaries always match.
- The same after a test `type(x) == "name"`: a region does not call `type`, so the name is not left in the dead slot. And a table that is not created is not left in dead slots either, and `setmetatable` called for no result may leave the table where stock leaves the function.
- The same in a loop over `ipairs` and after it: a region does not call the iterator, so the dead `(temporary)` slots above the loop's variables do not get the copy of the iterator, the table and the index that stock leaves there. The variables and the `(for state)` slots always match.
- More generally, a region does not store a value that nothing reads again (`vneeds` in `ljit_v_regs.c`), so `debug.getlocal` may show an older value in any dead `(temporary)` slot. A collection that runs inside a metamethod or a hook, or a step of the collector in the region, marks the whole frame: an object that only such a slot refers to can die earlier or later than in stock. (A freed object is never there: each collection marks or clears every slot before it frees anything. And at a call in Lua code, `collectgarbage()` too, what lies below the call is stored.) In functions without debug information, where every slot is a `(temporary)`, regions store as before.
- An order function of `table.sort` that looks at the frame of `sort` with `debug.getlocal` sees other `(C temporary)` values there.
- The registry (`debug.getregistry`) has one more key, a light userdata, for a table in which the JIT keeps its own objects.
- `select('#', ...)` in a region copies no arguments, so a recursion that ends with a stack overflow there can get one instruction further.
- A constructor with constant keys starts from a prepared table that has all its keys, without values. When a hook starts in the middle of it, the interpreter goes on with that table, so a field whose value is nil keeps a free node, and after later insertions `pairs` may give another order than in stock.
- After "not enough memory" at a table constructor, a traceback names the right line; stock names an earlier one.

*Hooks*

- A hook installed asynchronously (from a signal handler) may be noticed a few instructions late, never early. Hooks set with `debug.sethook` match stock exactly.

*Limits*

- The `lua` executable's allocator must not be called from a second thread.
- A nesting level Lua to C to Lua needs 40-120 bytes more C stack.
- Each state reserves 32 MB of addresses near the executable. There is room for about 120 states (60 without PIE); others run in the interpreter until one is closed.
- A state holds at most 24 MB of compiled code. Functions compiled later stay in the interpreter. A function with thousands of loops gets tier 2 only for the first ones that get hot.
- If a process gives up the right to make memory executable after the first compilation (`PR_SET_MDWE`, a seccomp filter on `mprotect`), what is compiled stays in use and nothing more is compiled. Given up earlier, the JIT stays off.
- The JIT needs 64-bit integers and doubles; `LUA_32BITS` needs `JIT=0`.

*Machines*

- arm64 and riscv64: a function with more than about 1 MB of machine code (some thousands of instructions) stays in the interpreter; on riscv64 also one with more than 127 registers.
- arm64: where `malloc` returns pointers with a tag in the top byte (Android, HWASan, MTE), nothing is compiled.
- arm64: a state that goes to another thread without a system call could in theory run stale code on the new CPU after code memory was reused (`testes-jit/icstress.c` tests it on hardware).
- arm64 and riscv64: a region with slots further than 255 (riscv64: 127) from the start of its frame is not compiled; its loop stays in tier 1.  On riscv64 that is one or two regions in 3 of 12 benchmarks.
- riscv64: a sandbox that refuses the system call for flushing instruction caches after the JIT has started is not noticed.
- arm64: with two NaNs, `+` and `*` return the first, as on amd64; stock built by GCC 16 for arm64 returns the second. Only the sign that `-(0/0) + 0/0` prints can differ.

Bugs of stock Lua 5.5 are the same here: they are reported upstream, not fixed in this tree.

## Correctness

`testes-jit/check.sh` (about 3 minutes on 16 CPUs) and `check.sh --full` (10 to 15). The full check has:

- the upstream suite with everything compiled, with an exit after every instruction and with the JIT off, also with assertions, sanitizers and a stack that moves at every chance;
- about 800 Lua programs compared with stock Lua (`testes-jit/run.sh`: 761 cases of the JIT, and a suite with libraries of other authors), without the JIT, with tier 1 only and with both tiers; the suite and the cases of that time ran 96% of the lines of stock's C code;
- tens of thousands of generated programs from 82 generators, some without debug information;
- mutation testing: each of the about 450 guards and decisions is removed once, and a test must notice (known exceptions: `KNOWN` in `mutate.sh`);
- checks of regions while they run (`ljit_v_test.c`): each value that is used again, and each tag, layout and bound that a region relies on, is compared with memory by plain C;
- checks of regions that fail on purpose (`LUA_JIT_FORCE`, test builds only), so that exits are taken which a program hardly ever takes;
- a verifier of the machine code against what GCC produced.

The Lua tests alone, without generated programs, run 98.5% of the lines and 91% of the branches of the JIT's C code, on amd64, arm64 and riscv64 (gcov), and 194 of the 213 kinds of templates of regions; the others are on ways out, in test builds or without a user.  `testes-jit/fuzzall.sh` runs a few new programs of all generators for a minute.

**Other machines and compilers** (2026-12-26). The region compiler had been written for amd64 and GCC. What it got wrong elsewhere, each found by the ordinary cases:

- Templates of tier 1 ran while registers of the region were in use (`MOVE`, `tr_why`): on riscv64, and with clang, they destroy other registers than with GCC on amd64. What runs before the registers are stored needs the signature of tier 2.
- It counted on seven integer registers where only amd64 had them. Now every machine has them.
- Constants of 64 bits went where only addresses fit (48 bits on arm64), and hashes above 2^31 where riscv64 takes a signed number: regions were refused.
- arm64: the prologue of a function did not reach a region over 1 MB away, so each call went through the probe. Only a build with assertions showed it.
- Windows: `long` has 4 bytes there, and strings of 8 to 15 bytes were copied wrongly, also without the JIT.

The JIT uses no atomic operations and no variables that states share: what counts the changes of classes belongs to the state (`luaJ_changes`).

Independent reviewers found what these checks had passed, each time after a large change: six bugs in the region compiler, a crash after a hook had yielded, a call into a freed function, a loop counter changed to a float by `debug.setlocal`. All are fixed and have a case. **A large change needs such a review.**

The last crash was found only on the morning of 2026-12-26, by a generated program (`fuzzgen_reg.lua`, seed 7032), after the final review of `jit-next3`: a loop that called the function in a variable twice could read upvalues before the check which function it was, with default settings, too. It is cured in 3feed500 (case `t2_val_isguard.lua`). `check.sh` passed on 3feed500 afterwards, all 61 steps, and so did all test files and 2,000 new seeds of the 82 generators in a separate run. The last wrong result was found the same day by `t2_val_rare.lua`, once `rawget` used the same template: a constant key of more than 40 characters, read from tables of several layouts, gave nil by default (66b59679, case `t2_val_longkey.lua`). `check.sh` passed on 86aec184, all 61 steps, and a second reader ran asan over all test cases and 2,050 new seeds without a fault. It passed again on db65a28a, the state after the portability changes, all 61 steps on Linux x86-64 with GCC 16.2, and so did asan over all test cases.

Four reviewers looked at the code of 2026-12-22, three of them only at mixtures of subsystems: collector, barriers, closures and finalizers; coroutines, to-be-closed variables, errors and the stack; hooks and the debug library. About 100,000 more programs: no wrong result. Their generators (`gc`, `coro`, `hook`) are part of the check. 400,000 programs of the eight older generators passed too.

Verification on amd64 of that state, no fault of the JIT found:

- 400,000 programs of eight generators against stock Lua.
- 101,500 of eleven generators with the cost rule of that time off, so that nearly every loop became a region.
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
| native recursion, call inlining for one program each | removed: helped fib and spectralnorm only |
| edits to Lua's string library | about 4% on two programs; too far from upstream |
| a pattern matcher of our own for `find`, `match`, `gmatch`, `gsub` | cycles of everyday programs -12%, some halved; left out by the owner's decision (2026-12-23, and again on 2026-12-24 after a second version had been written and reviewed): Lua's own code is to be used. Without any change of `lstrlib.c` it takes 550 lines. `make pgo` gets part of the gain from Lua's own matcher |
| operators in Lua without virtual tables | benchmarks +0.1%, general programs 0: the time is in the objects they create. They came in with those (2026-12-24) |
| virtual tables: learning types from other guards of the same version, guesses from types nearby, and sibling fields | each helped one program (raytrace or solar_system_leapfrog, 1 to 4%): out |
| virtual tables: reads in loops behind the constructor count as often as the loops may turn | tables that get real late stayed virtual: job_scheduler +5% instead of +1.4%, solar_system_leapfrog -35% instead of -42% |
| virtual tables: regions wait longer the larger they are | richards, peak_fit and matrixlib slower |

Measured on 2026-12-24 and 25 and left out (instructions, if nothing else is said):

| idea | result |
|:---|:---|
| regions that go on after a slow path taken in every turn | benchmarks +1.3%; with every loss cured 0.2% |
| one register for a value in some places and another elsewhere (live ranges split anywhere) | bound 1.8%; a prototype made matrixlib 10 times slower |
| fields and operands seen as integer and as float taken as "any number" at once | raytrace -5%, loans +60%, bigsum +17% |
| what one region learned about types shared with other regions (`jit-next3` does it for the types of items) | 0.0%, small loops -28 to +36% |
| aligned loop heads, other flags for GCC (112 sets) | 0 |
| prefaulting, a smaller threshold for huge pages, static linking | 0 |
| 24 other settings of 15 constants (thresholds, sizes to inline, weights of registers) | none better on all sets |
| real calls kept inside inlined functions, arguments in registers between functions | bound 1% of general programs for over 150 lines, not built |
| values stored to fields kept in registers over a loop | 0 to -0.35% |

**The region compiler of `jit-next2`** was gone through part by part on 2026-12-25. Each mechanism was switched off alone over 163 programs, and what is left has a program or a small loop that loses: upvalues in extra slots (motor_tuning +51%, a loop over globals 4 times), fields at several places (arena_game +2.6%), integer tags not stored again (perms, regsfull +1 to 1.5%), methods behind conditions (100 instead of 61 instructions). The sets do not show everything: a counter in an upvalue takes 1.4 times as long, and joining numbers to a string 2.4 times, without mechanisms that looked worthless there. So a part is removed only after a small loop made for it agrees.

## Known faults and open questions

- `fuzz.sh` fails when every seed of a run is RARE (`--gen zero --seeds 1373..1373 --stock --mode thr0,r1,r3`), so `soak.sh` can report a harmless seed.
- Mode `force` sets a hook count of 1 in builds with assertions, because larger ones fail an assertion about `L->top` that is not understood yet.
- A stress mode that gives regions up at random is missing: real give-ups take many failures, so tests seldom reach them.
- coroutines rarely (about 1 process in 80) took 30 to 65% more cycles for the same instructions; not looked at since 2026-12-23.
- `testes-jit/recover.sh` fails where `perf` can count instructions: its lists of loops that stay slower are from a machine without. About 14 of its kinds differ (2026-12-26, i9-14900K; the results of the programs are right).
- No code of the JIT was run on real arm64, riscv64 or Windows.
- A build without fused multiply-add (`MARCH=x86-64`) has no template for `//` of floats, so a region with one stays in tier 1.
- `fuzzgen_method.lua` keeps methods in weak tables: what such a program prints depends on when a collection comes, which differs from stock in the generational mode (seed 11521187; the same as stock after `collectgarbage("incremental")`).
- Some templates in `ljit_s_t2.c` have no user any more (`t2_iop_fdiv_*`, `t2_ifdivk_*`, `t2_ifdivp_*`, `t2_isk_*`, `t2_stt_*`, `t2_ldn_7`), and `stencilrefs.lua` does not see it, since its names with wildcards match them.
- The checks of regions compare values with memory. Wrong exits and wrong ways through a program are not their business: only the comparison with stock Lua shows those.

## Next

**How a step is done.** A branch and a prototype; an upper bound by counting before the code; instructions first (with a fixed `luai_makeseed`, else programs like interval_tree move by several percent), then cycles in paired rounds on the benchmarks and on at least 40 other programs, half of them everyday ones; mutation points; `check.sh`; a review by somebody who did not write it, about assumptions and not a repeat of the tests. Reviews found wrong results that every test had missed, many times. A change that adds or removes a branch on data has to be timed: one that left the counts level cost pagerank 22%. Judge what carries over by at least 20 programs that nobody has read.

**Not to be proposed again** without a new reason: tracing, an assembler, a code generator of our own; a pattern matcher or table code of our own. The owner allowed these exceptions, all on 2026-12-24: the string hash (`luaS_hash` reads 8 bytes at a time, `ljit_hash.h`); `table.sort` and `table.concat` by Lua's own steps, but without its C API (`ljit_table.h`); a full table whose keys are all short strings grows by code of the JIT (`newfield` in `ljit_r_table.c`), which leaves the nodes as `rehash` does; a few lines in Lua's table code for a number of each table's layout and for changes of a class.

### Known losses of speed

Results are right in all of them. Found by the reviews of 2026-12-26 and, `lua-bint`, by its author; all but those about `lua-bint` and shared methods were measured again on 79f4c174.

- A `while` that is the first statement in the body of a `for`: both loops begin at the same instruction, and the region compiler refuses the outer one (`vloops`, `ljit_v_scan.c`). 2.3 times the time of the same loop with a `local` before the `while`.
- Big integers with the library `lua-bint`: secp256k1 alone still takes longer than on `jit-next2`, 13%, and spends that on compiling, as it runs only about 45 ms. risc0 takes 0.89 of the time, rsa2048 0.83, secp521r1 0.97 (86aec184); on 3feed500 all four took 13 to 30% longer. Cured by an operation for `{table.unpack(t)}` (02a6c059) and better guesses for the items of a table that the compiler does not know (86aec184).
- Functions made by `load` and run once, with loops of about 100 turns, take 2.4 times as long as without the JIT: tier 1 compiles them for a few turns. With 1,000 turns both are level, with 1,600 the JIT loses again (1.2 to 1.3 times, tier 2), with 5,000 it takes 0.6 of the time. Counting a function's size into the threshold may help.
- Methods shared by classes whose objects have different layouts: about 1.2 times slower than before 27e84e15, which made arena_game 15 to 33% faster.
- With the collector stopped, a loop that makes tables which nothing needs until `collectgarbage("count")` has grown: 100 times slower than the interpreter, since those tables are not made and the count hardly grows.

### Loops that do not come back

`testes-jit/recover.sh` changes once what a compiled loop assumes. Most kinds recover: tables that grow, other types, other objects. What gets slower for good has one cause: the version for the new thing becomes the entry of the region, and versions only get less typed, so what is known to fail is not tried again. The kinds that are known to stay slower are `KNOWN` and `SLOW` in the script.
