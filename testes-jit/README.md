# testes-jit: JIT tests

One entry point:

| command | what | wall time |
|---|---|---|
| `testes-jit/check.sh` | quick check, run after every change | 3 min on 16 CPUs |
| `testes-jit/check.sh --full` | at a milestone; its fuzz seeds are new in every run (`FUZZ_BASE=N` repeats one) | 10 to 15 min on 16 CPUs |
| `testes-jit/port.sh ARCH` | a port (arm64, riscv64), cross-compiled, under qemu-user: the Lua tests (but for `late*.lua`, too slow there), pinned decisions, upstream files, hooks, 100 fuzz seeds per generator, the code verifiers, against stock Lua; its header says what it leaves out | 5 min on 8 CPUs |
| `testes-jit/port.sh windows` | 64-bit Windows: built by MinGW GCC, run by wine, all Lua tests and the rest against stock Lua for Windows; its header says what it leaves out | 1 min; the first time 2 |
| `CC=clang testes-jit/check.sh [--full]` | the same checks with clang on amd64, against stock Lua built by clang (`.build/stock-clang`): the order in which C evaluates arguments shows in a few error messages.  `CC=clang testes-jit/port.sh arm64`: the port. On riscv64 clang has no `preserve_none`, and builds the interpreter | as above |
| `testes-jit/port.sh --quick ARCH` | between two full runs of a port: the build, the stencils, a quarter of the cases (another one each time), some fuzz seeds | under 1 min |
| `CC=clang testes-jit/check.sh --light` | the same for clang | under 1 min |
| `testes-jit/soak.sh [MINUTES]` | generated programs with new seeds, on CPU time that nobody else wants; failures in `.build/soak/FAILED` | runs beside the work |
| `testes-jit/hw.sh` | first run on a real arm64 or riscv64 machine (see below) | a few min |

What to run when, so that nobody waits for a test that will not tell them anything:

- **While writing** (answers within a minute): the build `check`, the cases with everything compiled, `decide.sh`, `recover.sh`, some hundred seeds of the generator that makes the code that changed. Speed: instruction counts, which need no quiet machine.
- **Before a merge** (within 5 minutes, beside the review): `check.sh`, and `mutate.sh` for the points that were added or touched.
- **All the time**: `soak.sh` on the newest version.
- **At a milestone** (end of a round of work, or when asked): `check.sh --full`, all ports, clang, timing of everything.

Why: of 370 removed guards the cases notice 286, `asynchook` and `decide` 45, the generators 40 (`mutate.last`; some are noticed by two). What the tests did not notice was found by somebody else reading the code, or by a new generator made for the change.

check.sh prints one PASS/FAIL line per step and exits non-zero if any step failed.
Logs are in `.build/check/<step>.log`; every failing step names its log and the
first failing items. Every Lua process runs under `timeout`. The builds come
first; then all steps run at the same time, their jobs drawn from one pool of
one job per CPU of `GATE_CPUS` (default 16-31, the E-cores; `pool.sh`), so a
step's time includes waiting for the others. Jobs that took longest last time
(`.build/times-*`) start first. Builds and outputs are in `.build/`
(gitignored). If `GATE_CPUS` includes a P-core (0-15), the tests wait for a
running benchmark and hold new ones back (`bench/lib/cpulock.sh`, see
bench/README.md). It needs the stock Lua 5.5.1 binary `bench/.build/lua-stock`;
if that is missing, check.sh builds it with `bench/build-engines.sh`.

Modes: `off` LUA_JIT=0, `def` LUA_JIT_THRESHOLD=64 (both tiers wait 64 times), `dflt` nothing set (tier 2 waits longer; the steps suite and cases only), `thr0` LUA_JIT_THRESHOLD=0 (both tiers compile at
once: LUA_JIT_THRESHOLD is also what tier 2 counts to before it compiles a region, and before a
failing guard makes it compile one again), `tier1` thr0+LUA_JIT_TIER=1 (no regions), `rN` thr0+LUA_JIT_T2REGS=N
(at most N registers per class; builds with lua_assert and the config `check` only),
`exit` thr0+LUA_JIT_STRESS=exit, `tN` LUA_JIT_THRESHOLD=N, `fN` thr0+LUA_JIT_FORCE=N (checks of regions
that fail on purpose, below; the same builds as `rN`), `virt` thr0+LUA_JIT_VIRTUAL=1 (every table that can stay
uncreated does, also where it does not pay; the configs `check` and `mutate`), `force` `fN` with a new N, which a failure prints.

Steps (quick / `--full`):

| step | what |
|---|---|
| gate | `gate.sh`: builds the configs release and ltests (`--full` adds asan and hardstack). Runs each upstream `testes/*.lua` file in its own process (`suite.lua`, the same environment as all.lua) in modes off, thr0 and exit. Runs `stencilcheck.lua` on every config and `stencilrefs.lua` once. |
| rpalloc | `rpalloctest.c`: stress test of `lrpalloc.c`, the allocator of the `lua` executable, on its own (seeds 1 and 2; `--full` adds rpalloc-san: seed 3 under ASan+UBSan) |
| asynchook | `asynchook.c`, a host linked against the release build, runs `asynchook.lua` in modes off, def, thr0 and exit; the outputs must agree. It sets hooks as a signal handler does: from inside an allocation of compiled code and from SIGALRM, so that they arrive between two polls. It also yields from hooks. No synchronous hook reaches these checks. The same host opens many states, more than have room for compiled code, and runs `hookstate.lua`: signals at random moments of compiled loops, where every hook must see a state between two instructions. |
| dumpcheck | runs the release build on every program of `bench/programs` and `suite/programs` with `LUA_JIT_DUMP`, then `dumpcheck.lua` on the dump |
| suite, cases | `run.sh`: the Lua tests (below) under stock Lua against the release binary: `suite/` in modes off, tier1, thr0 and dflt (`--full`: def and exit too), `cases/` in all six, and in mode virt with the `check` build |
| vcheck | the cases by the value compiler alone in the `check` build, with its checks (`ljit_r_vck.h`, below) |
| run-ltests | `run.sh --self`: the same files under the ltests build (lua_assert and the self-check of regions on, the test library T: external strings, and a `luai_userstateyield` that checks where it is called), whose limits are not stock's: def, thr0 and exit against its own LUA_JIT=0 (`--full` adds run-asan: the same under the asan build) |
| decide | `decide.sh`: JIT decisions pinned by cases. Each `-- decide: TEXT` line of a case must be a substring of its tier-2 statistics line under `LUA_JIT_THRESHOLD=0 LUA_JIT_STATS=1` (e.g. `t2_luaout`: its loops get regions with their calls inlined). mutate.sh runs it for the decision mutants listed in its `DECIDE` (mutants that change what is compiled and not what it does, such as `t2.ver.cap`: how much code the versions of a region may have) |
| recover | `recover.sh`: for each kind of thing a region assumes (a global, a library function, a field, a method, a type, ...; `recover.lua`), a loop that relies on it is changed once, long after it was compiled, for good or for a while.  Is the loop in its regions again, long after?  Counted in region entries and, where `perf` works, in instructions per turn.  What does not come back today is listed in the script (KNOWN, SLOW).  `-v` prints both numbers.  mutate.sh runs it for the decision mutants, after decide.sh |
| fuzz-* | `fuzz.sh --stock`: generated programs under stock Lua against the `check` build (release with the self-check of regions, below) in modes off, def, thr0 and exit; the stock reference runs three times and a seed whose reference outputs differ is judged as fuzz.sh says below. Generators: general (`fuzzgen.lua`) and the others (`fuzzgen_<gen>.lua`, described below or in its first lines; `_gen.lua` is what they share). Quick runs 100 to 500 seeds per generator, `--full` 350 to 1700; check.sh says which modes (`rN`: thr0 with LUA_JIT_T2REGS=N, at most N tier-2 registers per class, so that regions keep most values typed in their slots). |
| corohost | the programs of the coro generator in a C host (`corohost.c`, below) |
| strip, strip-cases | programs of eight generators, and the cases, without debug information |
| force, fuzz-force | mode `force`: the cases, and 10 new programs of every generator. `--full`: all Lua tests twice, 150 programs per generator twice, 50 without debug information (strip-force), and the cases in the ltests and asan builds |
| mutate | `--full` only: `mutate.sh`, mutation testing of the guards (below) |

Self-check of regions (`ljit_r_trck.h`; builds with lua_assert, and the config `check`,
`make TESTS=-DLUAJ_T2CHECK`): before a region is installed its items are
replayed with a model of registers and slots taken from what the stencils do,
not from the states of the compiler, and compared with what the bytecode
means: operands, results, in-states of the nodes, memory and frames at every
exit.  It aborts with `tier-2 check: ...`; it lists the region.  A program need not take the wrong path, or print anything wrong, to
be caught.  It cannot see what is decided when the code runs (tests inside
stencils, the values an upvalue or a table has), the order of the operands of
a commutative float operation (NaNs), a rejected or badly chosen region, or
an error in its own table of what stencils read and write.

Checks of the value compiler (`ljit_r_vck.h`; `make TESTS=-DLUAJ_T2CHECK`): each value that a region
uses again, takes from a store or moves before a loop, and each tag, layout and bound that it relies on,
is compared with memory where it is used, by plain C that knows nothing of the compiler's rules about
what a store changes. It aborts with `value compiler check: ...`, the place in the program and both
values. Of 35 faults planted in the compiler it named 9, most of the others only show in the output:
wrong exits, control and arithmetic are not its business. It also looks whether each value is made
before its use on every way. A region needs 8 more slots then, so programs that print the size of the
stack differ. `LUA_JIT_VCHECK=0` switches it off.

Checks that fail on purpose (`ljit_r_force.h`; the builds with the self-check): most exits of regions
are hardly ever taken, because the program would have to break the check there. With `LUA_JIT_FORCE=N`
half of the checks of a region (fewer in its later versions) get an item in front that counts down, from 1 to
1023, small numbers as likely as large ones, and leaves through the exit of the check although it holds; a quarter of
them do so again and again. In front of a poll the item sets a count hook instead, as a signal handler
could, which removes itself. The output must still be stock's. The choice depends on N and the place in the
program only; what stays random is Lua's string-hash seed. The self-check runs after the items are in, so it
also proves that each forced exit gets the state it expects. With `LUA_JIT_STATS=1` every exit (`tr_exit`)
and every chosen check prints how often it was taken: kind (T: tier 1, I: interpreter, G: guard, S: slow path,
L: load) with what it learns (its `fb`), then body, call or index (in an inlined function or `__index`
function), and the version; `LUA_JIT_FORCE=0` only counts the exits.
Not forced: the way of a test that was not compiled, and the jump of a bridge's arithmetic to its MMBIN (there the
condition is part of the state: a MMBIN of two numbers raises an error), the second and later checks inside
one stencil (the first stands for them), what tier 1 checks. A hook wants room in the stack, so it
changes how many bytes are in use and when collections run: a case that prints that has a line `-- no hooks`, and
only its checks fail.

To rerun a failure narrowly, call the worker scripts directly. Each failure
line prints its rerun command.

- `gate.sh [--full] [--config c1,c2] [--mode m1,m2] [--file f1.lua,...] [--timeout S] [--src DIR] [--build] [-v]`.
  `--build` only builds.
  It snapshots `*.c *.h *.lua makefile testes/*.lua` into `.build/<cfg>/` and rebuilds only when their hash changes.
  Each file runs in portable mode, with stdin a pipe, `ulimit -S -s 1100` and `timeout 60`.
  Logs go to `.build/logs/`. SKIP_TABLE in gate.sh lists hardstack api/coroutine/cstack/errors (>60 s) and hardstack memerr (fails upstream).
  Stencil objects must stay uninstrumented: the makefile compiles them with STENCIL_CFLAGS plus only the `-D/-U/-I` flags of CFLAGS.
- `run.sh [--mode ...] [--lua BIN] [--stock BIN | --self] [--out DIR] [FILE|DIRECTORY|NAME ...]`: see below. Both binaries run as `lua`, under `env -i` with `LC_ALL=C`.
  Known GC-timing-sensitive case: `t2_deopt_tables`, which prints a dead temporary register through debug.getlocal.
- `fuzz.sh [--gen NAME] [--seeds A..B] [--n N] [--lua BIN] [--stock [BIN]] [--mode ...|none]`. The reference run has `timeout 5`, each mode `timeout 15` (so that load alone cannot fail a seed near the limit). A seed whose reference run times out is discarded.
  The program and the outputs of a failing seed stay in `.build/fuzz[-NAME]/`.
  Stability filter: the reference runs `FUZZ_REFRUNS` times (default 3), and stock Lua draws a new string-hash seed (time and ASLR) in every process.
  A seed whose reference outputs differ is no failure by itself: it is RARE if stock also prints, in up to `FUZZ_RECHECK` runs, what each mode printed, and FAILED otherwise (as when its program prints an address, a generator bug). UNSTABLE is only reported without stock or with `--mode none`.
  Before a DIFF is reported, stock runs up to `FUZZ_RECHECK` (4000) more times, for 60 s at most: a seed is RARE, which is no failure, when one of them prints exactly what the mode printed (a variant of stock that shows in a few runs out of a thousand; its other modes are still compared). So a FAILED seed printed what stock never did.
  So a FAILED line (DIFF or TIMEOUT) means that the engine differs from the reference. `--mode none` runs only the reference runs (checks a generator for stability, fast).
  Rules for generators (all follow them): print no address (`tostring` of a table or function, error messages with `0x...` unless stripped), no `pairs`/`next` order, no `#t` of a table that may have holes (stock Lua 5.5 picks the border with the per-process seed, `hash_search` in ltable.c: print whether the result is a border instead, as fuzzgen_table's `OL`, fuzzgen_spec's `LEN` and fuzzgen_t2's `BORDER` do), nothing that depends on time or on when the GC runs (`collectgarbage("count")`, `__gc` order, weak tables).
  The t2 generator (`fuzzgen_t2.lua`) writes functions with numeric loops and nests, called 40 times with argument, upvalue and table types that change between calls, and leaf functions called from the loops, which are inlined or not. Two seeds in three compare dead stack slots.

  The items generator (`fuzzgen_items.lua`) writes nests of loops over arrays of floats and fields, with what ends the facts a region has about tables (stores of other types, holes, swaps, arrays that grow, calls that change them), mostly in late calls, after compilation.

  The arr generator (`fuzzgen_arr.lua`) aims at what a region keeps of an array between two turns: its address. Most of its loops know the items of three tables and give a name another table (an assignment, a swap, a row, a callee's names) in between; the others also resize arrays, whose memory is used again at once.  Without the point `t2.arr.slot` 7 of 100 of its programs fail.
  The val generator (`fuzzgen_val.lua`) writes the loops that the value compiler takes (ljit_r_val.h): nests of loops over arrays, fields and upvalues with comparisons, breaks and sums whose type changes, called with other tables, sizes and types in between.
  The fill generator (`fuzzgen_fill.lua`) fills arrays in such loops: from 0 or 1 on, downwards, with holes or by `#t + 1`, with integers, floats, both, tables, strings and nil, and reads them again.
  The late generator (`fuzzgen_late.lua`) has objects that get keys after their constructor, on some ways only.
  The opt generator (`fuzzgen_opt.lua`) has variables in such loops that are nil until something is found: numbers and tables, tested, given up and found again.

  The alias generator (`fuzzgen_alias.lua`) has one array under several names, and between a load of an item and the next store what may end the knowledge that the item is there: another key, a nil, the hash part, a swap, a call.

  The rec generator (`fuzzgen_rec.lua`) writes recursive functions that begin with a way to return, with and without an effect before it, and brings other functions, closures, upvalues, argument types, yields, errors, hooks, collections and stack overflows late.

  The mm generator (`fuzzgen_mm.lua`) writes loops over objects with metamethods that are Lua functions, mostly `__index` functions that give methods, and brings other objects, methods, upvalues, yields, errors, hooks and the limit of C calls late.

  The virt generator (`fuzzgen_virt.lua`) writes loops over a small class of its own, whose constructors, methods and operators are random: objects that are not needed, or needed late (another path, an exit, a yield, an error, a closure, a collection), with fields that are missing, nil, constants, functions or other objects, two classes and userdata. With `LUA_JIT_VIRTUAL=1` in the environment a test build (`-DLUAJ_T2CHECK` or the mutate build) also keeps tables virtual where that does not pay, which reaches much more of the code that creates them late.

  The obj generator (`fuzzgen_obj.lua`) writes loops over objects that lead to each other: methods and metamethods that return objects, chains `o:a():b()`, objects in upvalues, several names of one object, behind `__index` functions and tables. (The mm generator has methods with scalar results only.)

  The chain generator (`fuzzgen_chain.lua`) writes hot loops of such calls, typed so that they seldom fail and are inlined whole: calls in the arguments of calls, results over the object, objects that `__index` gives itself and that are called, frames and argument counts of all sizes.  It is the one that found cases/t2_mm_self.lua, in one seed of 200 or so.

  The fact generator (`fuzzgen_fact.lua`) calls the same methods of the same objects several times in an iteration, with stores between them that change what an `__index` function gives.

  The glob generator (`fuzzgen_glob.lua`) changes what globals, C functions (also as the last argument of another call and in tail calls) and `assert` give between two uses in a hot loop: by any name of the table, by `_ENV`, by the debug library, in callees with an `_ENV` of their own.

  The lib generator (`fuzzgen_lib.lua`) calls functions of a table in a global or an upvalue (`math.floor`, `M.max`), on some paths only, and lets the table or the function become something else between two calls: by any name, any key, a metatable, a number, `_ENV`, the debug library, a finalizer.
  The given generator (`fuzzgen_given.lua`) nests loops that call methods and library functions in every turn, on objects in locals, upvalues or either, and changes an object, its class, a method or the functions' table in some turn, directly or in a call.
  The fixed generator (`fuzzgen_fixed.lua`) writes loops over fields and items that stay the same in every turn, and changes some of them late: by a store to a field of the same name, to an item, in a call or through a metatable.
  The store generator (`fuzzgen_store.lua`) writes loops that store to a field or an item and load it again in the next turn, with second names, parents, `__index` and `__newindex` that lead to different tables, changes from outside, errors and yields.
  `fuzzgen_stpress.lua` has more such places than registers, and `fuzzgen_parents.lua` looks fields up through long or cyclic chains of parents that change.
  `fuzzgen_long.lua` calls functions of 60 to 260 instructions without loops, which are inlined, with returns, types and functions that change late;
  `fuzzgen_concat.lua` joins strings and numbers of all kinds with `..`, also in small functions, as keys and in fields of tables that need not be created.

  The pair generator (`fuzzgen_pair.lua`) has the two lookups of `M.f` in all places of an expression, with jumps to the second one, closures of one function with several environments, stores of numbers beside the functions, late hooks that show the slots between the lookups, and errors that name them.

  The ipairs generator (`fuzzgen_ipairs.lua`) writes loops over `ipairs`, nested, with one or two variables, left in every way, whose table grows, shrinks, gets holes, items in the hash part, a metatable or is replaced, and in which `ipairs` is another function late.  It prints live variables only: dead slots differ (JIT_REPORT.md).

  The live generator (`fuzzgen_live.lua`) has more live integers, floats and tables than registers in one hot loop, with calls of C functions in between: what goes through the scratch register.

  The zero generator (`fuzzgen_zero.lua`) has arrays with items at 0 and below and moves items between the array part and the hash part.  About one seed in 400 is RARE: stock chooses the border of a table with holes by its string-hash seed.

  The carry generator (`fuzzgen_carry.lua`) writes loops that read the item stored one turn before, with other stores, conditions and jumps in between and steps other than 1.
  The sum generator (`fuzzgen_sum.lua`) writes loops whose sums start as integers and go on as floats on some ways only, or are too large or nil.

  The hof generator (`fuzzgen_hof.lua`) writes helpers with loops that call functions made at the call, kept or joined to other variables.  The iter generator (`fuzzgen_iter.lua`) writes `for ... in` loops over iterators written in Lua: closures with state, functions of state and control, with several results, errors and yields.
  The keep generator (`fuzzgen_keep.lua`) writes loops that look up the same tables in every turn (`o.rows[j][i]`), with stores that may replace one of them: by other names, by inlined functions, by keys in variables, of numbers, nil and tables.

  The open generator (`fuzzgen_open.lua`) is about calls of builtins whose results are all taken (`f(x, g(y))`, `return g(y)`, `{g(y)}`) and float `%`: the builtin is reached by many ways, and replaced late by functions with any number of results, that yield, raise, set a hook or show the frames around them.  Every fifth seed dumps the dead slots too.
  The dead generator (`fuzzgen_dead.lua`) shows, from a hook set late, what such calls leave in dead slots.
  The temps generator (`fuzzgen_temps.lua`) keeps temporaries alive over what ends a register: lists with `...` and calls, closures, `<close>`, metamethods that yield.
  `--strip` (fuzz.sh, run.sh) runs the programs without debug information, on both sides: names of variables may hide a mistake in tier 2, and code from `string.dump(f, true)` or `luac -s` has none.  A case with a line `-- needs names` is left out, where stock itself prints something else each time.

  The newkey generator (`fuzzgen_newkey.lua`) stores new keys of every kind in tables whose fields and items the loop reads before and after.
  The all generator (`fuzzgen_all.lua`) mixes in the same loops what regions do about tables looked up in every turn, values nobody reads, functions with `...`, iterators, tables that are not created, operators, lists that grow and shrink, and builtins on all these tables.  The changes that end what a region knows (other tables, metatables, functions, hooks, collections, yields) come through `pcall(fs[i])`, so that the region is not left before them.  Its count hooks run at other instructions in an `ltests` build: compare that with itself (`LUA_JIT=0`).

  Others, each named by what it is about; the head of the file says more:
  - calls: `call` (all shapes, `debug.getinfo` of the callee), `callmm` (`__call`), `sel` (`select` of `...`), `frame` (inlined functions with locals of the caller as upvalues), `known` (conditions made of small functions), `constarg` (inlined functions that get constants);
  - metamethods: `cmp` (`__lt`, `__le`, `__eq`), `lencat` (`#`, `..`), `idx` (`__index` and `__newindex` with keys in variables), `newindex` (tail calls and yields in them), `method` (methods found through chains of classes that change);
  - objects: `late` (fields set after `setmetatable`), `subobj` (tables in fields and items), `turn` and `vec` (objects of one turn, sums of vectors), `objkeys` (keys of every type), `grow` (constructors whose tables get or lose names later);
  - loops: `press` (more values than registers), `sums` (keys as `(y - 1) * w + x`), `swap` (what a loop looks up in every turn is stored there, too), `tabends` (`insert`, `remove`, `#t`), `str` (the string library).

  The mix generator (`fuzzgen_mix.lua`) takes the programs of gc, coro and hook by turns and makes their classes `__index` functions, so that these meet collections, yields, errors and hooks.

  The reg generator (`fuzzgen_reg.lua`) aims at the region compiler: functions called 150 times (enough for tier 1 and then tier 2, so whole bodies become regions; those of t2 run 40 times and do not at the default threshold), nests three deep with `break` and `goto`, runs of plain arithmetic, copies pending over the branches of `and`/`or` arguments, upvalue moves, inlined leaves with one, two or no results, methods, small library functions, helpers that change object layouts, metatables, upvalues, locals (debug.setlocal) and globals.
  Its frame dumps print dead `(temporary)` slots, whose values stock itself changes in up to 1% of the runs of some programs: about 2 seeds in 10,000 are UNSTABLE or RARE (above).  Half of the dumping programs (`% 12 == 9`) have no loop over `ipairs` and print these slots; the others leave them out, since such a loop in a region leaves other values there (JIT_REPORT.md).  With a hardstack build set `REG_NOTEMPS=1`, which leaves these slots out: there about 5% of the seeds differ in them.
  Calls of `math.exp`, `fmod`, ... and `assert` (its results used, and replaced by another function late) are everywhere, also in the leaves.
  By seed: `% 2` shapes change, `% 3 == 1` numbers only, `% 4 == 1` upvalues joined to locals of the running frame (debug.upvaluejoin), `% 5 == 2` coroutines, `% 6 == 3` frame dumps, `% 7 == 3` hooks.

  The slot generator (`fuzzgen_slot.lua`) asks which type a slot has in memory: more live integers than registers, variables that turn from integers to floats and back, slots that blocks, loops and calls use in turn, locals written from outside, loops without a turn.  Live variables are dumped, temporaries are not.

  The builtin generator (`fuzzgen_builtin.lua`) calls the small library functions of `ljit_s_intr.c` in loops and small functions: by name, by other names, as arguments and in tail calls, with arguments whose types change and functions that are replaced.  The rand generator (`fuzzgen_rand.lua`) does it for `math.random`.
  The pcall generator (`fuzzgen_pcall.lua`) calls small functions by `pcall` in loops; at some turns an operand has another type, and its metamethods show the frames, count C calls, raise errors, yield, set hooks or change values.

  The gc generator (`fuzzgen_gc.lua`) mixes barriers, upvalues, weak tables, finalizers, loaded functions and collections in hot loops. Odd seeds print finalizer order and weak tables (collector stopped, full collections only), even seeds let it run. With the test library, and with `GCFUZZ_HARD=1` in a build with `-DHARDMEMTESTS`, it reaches far more: see its header.
  The coro generator (`fuzzgen_coro.lua`) writes nests of functions, loops, pcall/xpcall, coroutines, `<close>` variables, closures and errors that print every event with an order number.  What happens (a yield, an error, a break, what a `__close` does) is drawn at run time, so that paths change after compilation.
  In the host `corohost.c` (step corohost: against its own LUA_JIT=0) its programs also go through the C API: `lua_callk`, `lua_pcallk`, `lua_yieldk`, `lua_toclose`, `lua_closethread`, hooks that yield, and with `CORO_FAIL=1` in the environment requests for memory that fail (use a runner that passes it on: fuzz.sh runs programs under `env -i`).
  A build with ltests.h has other stack limits: compare it with a stock Lua built the same way.

  The hook generator (`fuzzgen_hook.lua`) puts hooks and debug calls everywhere: in callees, metamethods, iterators, `__close`, coroutines, message handlers and hooks, with `FUZZHOOK_GC=1` in finalizers too.  Every event is logged with what `debug.getinfo` says.

  `FUZZ_DUMP=1` makes the table generator dump every slot of a frame (cases/table_deadslot_anchor.lua is the bug it found). Stock's dead slots depend on its hash seed: use binaries with a fixed `luai_makeseed` under `setarch -R`, and compare the modes with `off`.

- `rpalloctest.c` tests `lrpalloc.c` alone: random operations over every size class with checked contents, impossible sizes, injected mapping failures, its bookkeeping, and that everything is given back at the end.

## The Lua tests (run.sh, suite/, cases/)

A test is a Lua program that prints. `testes-jit/run.sh` runs each one in stock Lua 5.5 and in this
Lua with LUA_JIT=0, with tier 1 only and with both tiers at once; output, errors and exit status must be
the same bytes. **To add a test, drop a `.lua` file into a folder**; to run some,
`run.sh suite/lang late-tables my/file.lua`.

- `suite/lang` the language, `suite/lib` the libraries, `suite/debug` messages, tracebacks, hooks,
  `suite/programs` ordinary programs, `suite/libs` libraries of other authors with their tests,
  `suite/bugs` programs that once broke something: a fixed bug gets its test here or in `cases/`.
- `cases/` tests of the JIT's own decisions: guards, facts, exits. `decide.sh` pins what the JIT does on them.
- `suite/_vendor` code of others: `suite/ORIGINS.md` lists authors, versions, licences and changes. Names that start
  with `_` are not tests.
- `suite/_lib.lua` prints values without addresses; its `case(name, f)` calls `f` 30 times and prints each result that is new.
  `suite/_late.lua` crosses pieces of code with events: hot loops in which a function, a type or a
  metatable changes late. This finds more than any other file, so extend its lists first.
- Rules: no address, no `pairs` order, no clock, no `math.random` without a seed, no number of calls of `table.sort`'s
  comparison over 100 elements, no `#t` of a table with holes, files only from `os.tmpname` and removed.
  Check a new test for this against stock itself:
  `run.sh --lua ../bench/.build/lua-stock --mode off,def,tier1,thr0,exit FILE`.
- `run.sh` limits the CPU time of a process (30 s, `DIFF_TIMEOUT`), so that a busy machine fails no test.
- Lines a file may have: `-- no hooks` (mode `force`), `-- may crash` (stock dies of it too), `-- release only` (not with `--self`).
- The whole must stay under a minute in stock Lua (the last line of `run.sh` says how long it was; on a busy machine more).

`coverage.sh` shows what the tests cover of stock's C code. What they miss (3% of the lines) needs the C API, a failed
allocation or a string of gigabytes.

## Mutation testing (mutate.sh)

Every guard (and, in tier 2, every decision that
code relies on: what a store, a bridge or a call makes the region forget,
what it writes back before an exit) has a mutation point: a name
that a test build (`-DLUAJ_MUTATE`, gate.sh config `mutate`) can suppress at
run time with `LUA_JIT_MUTATE=<name>`; `LUA_JIT_MUTATE=list` prints them.
Declare one in an emitter as `if (!luaJ_mutated("t2.exit.flush")) ...`, in a
stencil as `if (!JIT_MUTATED("t1.ncache.key") && check fails) goto slow;`
(ljit_emit.h, ljit_stencil.h); a suppressed check must act as passed.  In
other builds both forms are the constant 0.

`mutate.sh [--only a,b|--match RE|--since COMMIT] [-j N] [--full] [--keep]
[--save]` runs the checks once per point and fails if a mutant SURVIVES (no
check differs from stock): a guard that no test needs is a hole in the tests,
to be closed with a case (printing every intermediate value) or a generator
feature.  Each mutant first meets the checks that caught it before
(`mutate.last`, "POINT CHECK" lines, tracked in git; `--save` adds new
catches).  If they miss, or there are none, the quick set follows.  A
remembered check should catch its mutant on every string-hash seed (a new one
per process): if it misses now and then, write a case that builds the layout
it needs, as `cases/table_newkey_free.lua` and `cases/table_ncache_size.lua`
do, instead of saving more lucky catches.
Do not edit a case while mutate.sh runs: it compares with an output of stock
taken at the start, so that every later mutant would look caught.  All these checks must first pass
without a mutant.  `--since COMMIT` runs only the points whose source file
changed since COMMIT: for development, since a change elsewhere can also make
a guard untested; `check.sh --full` runs all points.  Quick set per
mutant, stopping at the first catch: fuzz programs of eight generators (40
seeds) in thr0, every Lua test in thr0 and exit, then `asynchook.lua` (asynchook.c linked against the mutate build) in thr0,
exit and def against its LUA_JIT=0 output; a hook point (name with hook,
poll, gconly or protonly) runs asynchook first, its usual catcher.
Survivors escalate to the full set in parallel chunks: 400 seeds of these
generators in thr0/exit/def, every case in def, and
the upstream testes files in thr0 and exit.  A point whose mutant is
equivalent (provably no behaviour change, e.g. a check subsumed by another)
is not a point: remove it and say why in a comment.

## Fuzz generator for speculation (fuzzgen_spec.lua)

OOP and numeric programs whose types, shapes and metatables change on rare
iterations; one output line per iteration with every value, object dumps
every 16.  Add a statement kind with `feature(name, weight, gen)` (see the
header); `FUZZSPEC_ONLY=a,b` restricts the features when reducing a failure.

## First run on a real arm64 or riscv64 machine (hw.sh)

Run `port.sh ARCH`, then `hw.sh pack ARCH`; copy `.build/hw-ARCH.tar.gz` to the
machine, unpack it and run `./hw.sh run` (static binaries: no compiler
needed). It looks for what qemu hides: `icstress` lets pairs of threads on two CPUs
pass a state on and run new code at the address of old code (a wrong result means
stale instructions); `icache` checks that all code is flushed before it becomes
executable, with a full arena; then come all cases against stock Lua, both tiers at
once and with the default threshold, and four loops timed against stock. Send back
the whole output: its first lines say which kernel, page size and CPU it was. Try a
kernel with pages of 16 or 64 KB too, if there is one.

## Other compilers and systems

- clang: tested with versions 23 and 24 on Linux. Tables of stencils
  (`ljit_stencils.h`) made on another machine need the same major version there:
  ljit.c does not compile with others.
- clang's `-fsanitize=undefined` needs `-fno-sanitize=function`, and
  `-fsanitize=cfi-icall` cannot be used: compiled code is called, and calls,
  through types that they do not know (`JIT_CONTINUE`).
- Windows: an error is a `longjmp` that only restores registers. The C functions
  it leaves run no C++ destructors and no SEH handlers, and an exception (C++ or
  SEH) cannot cross compiled code.

## Machine-code verifiers

- `scratchcheck.sh OBJDUMP REGISTER OBJ.o ...` looks at the machine code of tier 2's stencils: only those with an integer 5 in their name use the scratch register; only `t2_fcall`, `tm_ipnext`, `tr_deopt` and `t2_probe` call a function (the self-check takes the scratch as lost there), and none uses it from the call on. `port.sh` runs it for arm64 and riscv64; on x86-64 ljitgen refuses such a stencil at every build.
- `stencilcheck.lua HEADER.h OBJ.o ...` proves that the stencils ljitgen
  re-laid out and packed into `ljit_stencils.h` are the programs GCC compiled.
  It decodes the objects (x86-64: `objdump -d`; arm64, riscv64: itself) and the generated code blob, then checks
  a bisimulation from the entry: the same non-branch bytes and relocations,
  the same conditions or inverted ones with swapped successors, and the same
  holes. It also checks the main/cold split, `tail_hole`, rodata placement,
  that no PC-relative operand in moved code is left unrelocated, and the
  shared code/relocation storage.
- `stencilrefs.lua [SRCDIR]` lists the stencils that no emitter can select:
  not an opcode's default, no `JIT_ST_<name>` in the macro-expanded
  `ljit.c`/`ljit_r_*.c`, and no match of a tier-2 `stidx` format. It fails if
  there is any.
- `dumpcheck.lua [-arm64 | -riscv64] DIR` checks code dumped with `LUA_JIT_DUMP=DIR`:
  - item and cold-part boundaries;
  - items are contiguous;
  - every direct jump or call lands in its own item, at an item start, on a
    helper or on a veneer;
  - RIP-relative operands.
