# testes-jit: JIT tests

One entry point:

| command | what | wall time |
|---|---|---|
| `testes-jit/check.sh` | quick check, run after every change | 53 s on 8 CPUs, less on 16 (cold build: +10 s) |
| `testes-jit/check.sh --full` | before a commit or merge | 6 min on 8 CPUs, less on 16 |

It prints one PASS/FAIL line per step and exits non-zero if any step failed.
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

Modes: `off` LUA_JIT=0, `def` default threshold, `thr0` LUA_JIT_THRESHOLD=0 (both tiers compile at
once: LUA_JIT_THRESHOLD is also what tier 2 counts to before it compiles a region, and before a
failing guard makes it compile one again), `rN` thr0+LUA_JIT_T2REGS=N,
`exit` thr0+LUA_JIT_STRESS=exit, `tN` LUA_JIT_THRESHOLD=N.  Tier S (fuzz.sh,
mutate.sh; the knobs are ignored by binaries without tier S): `spec0`
thr0+LUA_JIT_SPEC_THRESHOLD=0, `specs1`/`specs7` spec0+LUA_JIT_SPEC_STRESS=1/7
(every k-th tier-S guard fails), `specx` spec0+LUA_JIT_STRESS=exit.

Steps (quick / `--full`):

| step | what |
|---|---|
| gate | `gate.sh`: builds the configs release and ltests (`--full` adds asan and hardstack). Runs each upstream `testes/*.lua` file in its own process (`suite.lua`, the same environment as all.lua) in modes off, thr0 and exit. Runs `stencilcheck.lua` on every config and `stencilrefs.lua` once. |
| rpalloc | `rpalloctest.c`: stress test of srpmalloc and `lrp_alloc`, the allocator of the `lua` executable, on its own (seeds 1 and 2; `--full` adds rpalloc-san: seed 3 under ASan+UBSan with sweep stride 8) |
| asynchook | `asynchook.c` (a host linked against the release build) runs `asynchook.lua` in modes off, def, thr0 and exit; the outputs must agree. It sets hooks the way a signal handler does: from inside an allocation that compiled code makes without polling the trap afterwards (SETLIST's array resize), and from SIGALRM (once, `alarm`, to stop endless loops; periodically, `tick`, to arm a hook that lands at a region's back-edge poll: 't2-inline-frame' and 't2-builtin-frame' dump every slot of the frame of a loop with an inlined callee or a builtin, '(temporary)' ones included, and look for an instruction of the same iteration where the interpreter has exactly that frame; 't2-inline-join' joins an inlined callee's upvalue to the running loop's local). It is the check of the mutants `t2.for.poll` and `t2.jmp.poll`. This covers the back-edge trap polls of tier 1 and tier 2, the hook tests of the prologue, RETURN0/RETURN1, the CALL intrinsics and the stress-mode exit stub (count hooks: no instruction the interpreter does not count before its next `updatetrap`), which no synchronous hook change reaches (a hook set by Lua code is always seen by the poll after the call that set it). It also yields in a thread that `lua_resume` does not run (`callthread`), which needs a host in C |
| dumpcheck | runs the release build on every core and ext benchmark with `LUA_JIT_DUMP`, then `dumpcheck.lua` on the dump |
| diff | `diff.sh`: every `cases/*.lua`, LUA_JIT=0 against def, thr0 and exit of the same binary; diff-ltests: the same under the ltests build (lua_assert and the self-check of regions on, and the test library T: external strings) (`--full` adds diff-asan: the same under the asan build). A case that dies of a signal, an assertion or a sanitizer report is a failure (`CRASH`) in every mode, LUA_JIT=0 included, even when all modes die alike, unless it has a line that starts with `-- may crash` |
| stockdiff | `stockdiff.sh`: every case under stock Lua against the release binary in modes off, def, thr0 and exit. This step catches runtime changes, which also show under LUA_JIT=0 |
| decide | `decide.sh`: JIT decisions pinned by cases. Each `-- decide: TEXT` line of a case must be a substring of its tier-2 statistics line under `LUA_JIT_THRESHOLD=0 LUA_JIT_STATS=1` (e.g. `t2_luaout`: its loops get regions with their calls inlined). mutate.sh runs it for the decision mutants listed in its `DECIDE` (mutants that change what is compiled and not what it does, such as `t2.fb.shared`: what a failed guard teaches the other regions of the function) |
| fuzz-* | `fuzz.sh --stock`: generated programs under stock Lua against the `check` build (release with the self-check of regions, below) in modes off, def, thr0 and exit; the stock reference runs three times and a seed whose reference outputs differ is UNSTABLE (see fuzz.sh below). Generators: general (`fuzzgen.lua`), t2, call, table, str and spec (`fuzzgen_<gen>.lua`). Quick runs 500 seeds per generator (200 for str). `--full` runs 2000-5000 per generator, and adds modes t1, t7 and r0, r1, r2 for t2 (`rN`: thr0 with LUA_JIT_T2REGS=N, at most N tier-2 registers per class, so that regions keep most values typed in their slots). spec also runs the tier-S modes spec0, specs1, specs7 and specx. |
| mutate | `--full` only: `mutate.sh`, mutation testing of the guards (below) |

Self-check of regions (`ljit_r_trck.h`; builds with lua_assert, and the config `check`,
`make TESTS=-DLUAJ_T2CHECK`): before a region is installed its items are
replayed with a model of registers and slots taken from what the stencils do,
not from the states of the compiler, and compared with what the bytecode
means: operands, results, in-states of the nodes, memory and frames at every
exit.  It aborts with `tier-2 check: ...`; `LUA_JIT_T2DEBUG=2` adds the
region.  A program need not take the wrong path, or print anything wrong, to
be caught.  It cannot see what is decided when the code runs (tests inside
stencils, the values an upvalue or a table has), the order of the operands of
a commutative float operation (NaNs), a rejected or badly chosen region, or
an error in its own table of what stencils read and write.

To rerun a failure narrowly, call the worker scripts directly. Each failure
line prints its rerun command.

- `gate.sh [--full] [--config c1,c2] [--mode m1,m2] [--file f1.lua,...] [--timeout S] [--src DIR] [--build] [-v]`.
  `--build` only builds.
  It snapshots `*.c *.h *.lua makefile testes/*.lua rpmalloc/` into `.build/<cfg>/` and rebuilds only when their hash changes.
  Each file runs in portable mode, with stdin a pipe, `ulimit -S -s 1100` and `timeout 60`.
  Logs go to `.build/logs/`. SKIP_TABLE in gate.sh lists hardstack api/coroutine/cstack/errors (>60 s) and hardstack memerr (fails upstream).
  Stencil objects must stay uninstrumented: the makefile compiles them with STENCIL_CFLAGS plus only the `-D/-U/-I` flags of CFLAGS.
- `diff.sh [--lua BIN] [--mode def,thr0,exit] [--out DIR] [CASE ...]`. Outputs go to `.build/diff/` (check.sh: `diff-ltests/`, `diff-asan/` for those builds). `cases/_harness.lua` runs each case 60 times and prints the first and last results.
- `stockdiff.sh [--lua BIN] [--stock BIN] [--mode off,def,thr0,exit] [CASE|FILE ...]`. Both binaries run as `lua`, under `env -i` with `LC_ALL=C`. Outputs go to `.build/stockdiff/`.
  Known GC-timing-sensitive case: `t2_deopt_tables`, which prints a dead temporary register through debug.getlocal.
- `fuzz.sh [--gen NAME] [--seeds A..B] [--n N] [--lua BIN] [--stock [BIN]] [--mode ...|none]`. The reference run has `timeout 5`, each mode `timeout 15` (so that load alone cannot fail a seed near the limit). A seed whose reference run times out is discarded.
  The program and the outputs of a failing seed stay in `.build/fuzz[-NAME]/`.
  Stability filter: the reference runs `FUZZ_REFRUNS` times (default 3), and stock Lua draws a new string-hash seed (time and ASLR) in every process.
  A seed whose reference outputs differ is reported as UNSTABLE, apart from FAILED: the generated program prints something that stock Lua itself does not fix, a generator bug to fix.
  Before a DIFF is reported, stock runs up to `FUZZ_RECHECK` (4000; 150 with `--mutate`) more times, for 60 s at most: a seed is RARE, which is no failure, when one of them prints exactly what the mode printed (a variant of stock that shows in a few runs out of a thousand; its other modes are still compared). So a FAILED seed printed what stock never did.
  So a FAILED line (DIFF or TIMEOUT) means that the engine differs from the reference. `--mode none` runs only the reference runs (checks a generator for stability, fast).
  Rules for generators (all six follow them): print no address (`tostring` of a table or function, error messages with `0x...` unless stripped), no `pairs`/`next` order, no `#t` of a table that may have holes (stock Lua 5.5 picks the border with the per-process seed, `hash_search` in ltable.c: print whether the result is a border instead, as fuzzgen_table's `OL`, fuzzgen_spec's `LEN` and fuzzgen_t2's `BORDER` do), nothing that depends on time or on when the GC runs (`collectgarbage("count")`, `__gc` order, weak tables).
  The t2 generator (`fuzzgen_t2.lua`) writes functions with numeric loops and nests, called 40 times with argument, upvalue and table types that change between calls. Regions compile any opcode: math.floor/sqrt/abs through an upvalue or a local (`FLR`, `SQ`, `lf` and a callee chosen in the loop) inline under identity guards, Lua callees inline under a Proto guard, any other call as a bridge to tier 1.
  It also writes leaf functions called from the loops (inlining): through upvalues `L1..L5` (reassigned by the driver to closures of other Protos, closures of the same Proto with other upvalues, a builtin, a callable table) and through a local `cf` (closures at nesting depths 1 and 2 capturing the loop function's locals, a captured slot closed and reused; reassigned in the loop). The callees do arithmetic on parameters and upvalues, array reads, parameter writes, table stores, upvalue writes, branches, loops and calls, with 0 to 2 results and wrong arities at the call; what is not inlined (vararg, missing arguments, two results, a body with an instruction that needs a bridge) appears too. Arguments come from `AV`, whose elements turn from integers to floats, strings or a table with arithmetic metamethods after a few iterations, so that guards fail inside inlined bodies. Dead slots are observed: in two seeds in three (`DUMPON`, which stops the collector, as an atomic step clears the dead part of a frame at points that depend on memory accounting) the metamethods of `MO` and of the tables with holes, and `DH + 0` after every loop, print every slot of the two frames below them with debug.getlocal, '(temporary)' ones included: an inlined callee's frame, made real for a metamethod called from its body, and after its body returned (the caller's dead slots after the loop); `deep` expressions before calls put varying values in the caller's slots that a callee frame overlaps. The case t2_inl_mut has the same by hand. Upvalues that alias the loop's own frame (debug.upvaluejoin into a running frame: points `t2.upv.ok`, `t2.upv.frameget`, `t2.upv.frameset`, `t2.upv.cframe`, `t2.upv.base`): in one loop function in three, for some calls, the numeric upvalues of a leaf, of the loop function itself, or one upvalue (a table, a builtin, its callee) or what `cf` captured are joined (`UJ`, `UJ1`) to a local of the running frame, mostly one the loop writes (`jv`, read through the joined upvalue of the inlined leaf `LJ`, of the function itself `UJV`, or of a direct child `jf` whose upvalue is statically the unwritten parameter `c`); restored at the next call and after the loop. The case t2_upv_alias catches these mutants.
  `fuzz.sh --gen t2` reports how many programs ran a region with an inlined callee (`LUA_JIT_STATS`' `inlined: compiled N, entries M`, one extra thr0 run per seed): about 90%.

  The reg generator (`fuzzgen_reg.lua`) aims at the region compiler: functions called 150 times (enough for tier 1 and then tier 2, so whole bodies become regions; those of t2 run 40 times and do not at the default threshold), nests three deep with `break` and `goto`, runs of plain arithmetic (the cost rule `TR_MINGAIN` rejects a loop with too little of it), copies pending over the branches of `and`/`or` arguments, upvalue moves, inlined leaves with one, two or no results, methods, small library functions, helpers that change object layouts, metatables, upvalues, locals (debug.setlocal) and globals.
  Its frame dumps print dead `(temporary)` slots, whose values stock itself changes in up to 1% of the runs of some programs: about 2 seeds in 10,000 are UNSTABLE or RARE (above).  With a hardstack build set `REG_NOTEMPS=1`, which leaves these slots out: there about 5% of the seeds differ in them.
  By seed: `% 2` shapes change, `% 3 == 1` numbers only, `% 4 == 1` upvalues joined to locals of the running frame (debug.upvaluejoin), `% 5 == 2` coroutines, `% 6 == 3` frame dumps, `% 7 == 3` hooks.
  Many more loops become regions in a private build with `TR_MINGAIN 0` (ljit_r_tr.c); reproduce what it finds there with a normal build.

  Frame dumps of the table generator (`FUZZ_DUMP=1`, even seeds): every slot of the frames below a metamethod and after statements (through an `__index` probe at `ci->top`), with the collector stopped, so that what each instruction leaves in dead slots is compared (cases/table_deadslot_anchor.lua is the bug it found). Off in check.sh: stock's dead slots also depend on the string-hash seed and heap addresses, so run it with binaries built with `LOCAL="'-Dluai_makeseed()=0x5eedu'"` under `setarch -R`, comparing the JIT modes with `off` of the same binary (`FUZZ_DUMP=1 fuzz.sh --gen table --lua WRAPPER --mode def,thr0,exit`); against stock, seeds that also differ in `off` are that layout noise.

- `rpalloctest.c` tests srpmalloc (`rpmalloc/`) and `lrp_alloc` (lrpalloc.c, whose usual cases are inline) on their own:
  `cc -std=gnu99 -O2 -I. -o rpalloctest testes-jit/rpalloctest.c liblua.a -lm -ldl && ./rpalloctest SEED SECONDS [STRIDE]`.
  Random malloc/calloc/aligned/realloc (`lrp_alloc`)/free over every size class, the
  small/medium/large/huge limits and multi-MB blocks, each block filled with an address-derived pattern
  checked before every realloc and free; impossible sizes (near SIZE_MAX, calloc overflow) must fail;
  mapping failures injected through the config callbacks (the Nth request, for every N; random 2%;
  bursts) must surface as NULL with the allocator still usable; every mapping must be released by
  `rpmalloc_finalize`. check.sh builds it into `.build/rpalloctest-*`.

## Mutation testing (mutate.sh)

Every guard (and, in tier S, every kill rule; in tier 2, every decision that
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
do, instead of saving more lucky catches.  Every `t2.*` point
is caught by a case, a pinned decision or asynchook.lua, none by a fuzz seed.
Do not edit a case while mutate.sh runs: it compares with an output of stock
taken at the start, so that every later mutant would look caught.  All these checks must first pass
without a mutant.  `--since COMMIT` runs only the points whose source file
changed since COMMIT: for development, since a change elsewhere can also make
a guard untested; `check.sh --full` runs all points.  Quick set per
mutant, stopping at the first catch: fuzz programs of every generator (40
seeds) in thr0 and spec0, every case in thr0 and exit, spec fuzz in specs1,
then `asynchook.lua` (asynchook.c linked against the mutate build) in thr0,
exit and def against its LUA_JIT=0 output; a hook point (name with hook,
poll, gconly or protonly) runs asynchook first, its usual catcher.
Survivors escalate to the full set in parallel chunks: 400 seeds per
generator in thr0/exit/def/specs1/specs7, every case in def and specs7, and
the upstream testes files in thr0 and exit.  A point whose mutant is
equivalent (provably no behaviour change, e.g. a check subsumed by another)
is not a point: remove it and say why in a comment.

## Fuzz generator for speculation (fuzzgen_spec.lua)

OOP and numeric programs whose types, shapes and metatables change on rare
iterations; one output line per iteration with every value, object dumps
every 16.  Add a statement kind with `feature(name, weight, gen)` (see the
header); `FUZZSPEC_ONLY=a,b` restricts the features when reducing a failure.

## Machine-code verifiers

- `stencilcheck.lua HEADER.h base:OBJ.o ...` proves that the stencils ljitgen
  re-laid out and packed into `ljit_stencils.h` are the programs GCC compiled.
  It decodes the objects (`objdump -d`) and the generated code blob, then checks
  a bisimulation from the entry: the same non-branch bytes and relocations,
  the same conditions or inverted ones with swapped successors, and the same
  holes. It also checks the main/cold split, `tail_hole`, rodata placement,
  that no PC-relative operand in moved code is left unrelocated, and the
  shared code/relocation storage.  Named rules apply by stencil-name
  prefix (RULES): `guards-before-stores` (prefix `S_`, tier S contract C2):
  no memory store or call precedes, on any path, a branch to the exit hole
  X0; a self-test on hand-made code runs every time.
- `stencilrefs.lua [SRCDIR]` lists the stencils that no emitter can select:
  not an opcode's default, no `JIT_ST_<name>` in the macro-expanded
  `ljit.c`/`ljit_r_*.c`, and no match of a tier-2 `stidx` format. It fails if
  there is any.
- `dumpcheck.lua DIR` checks code dumped with `LUA_JIT_DUMP=DIR`:
  - item and cold-part boundaries;
  - items are contiguous;
  - every direct jump or call lands in its own item, at an item start, on a
    helper or on a veneer;
  - RIP-relative operands.
