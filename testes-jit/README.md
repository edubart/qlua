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

Modes: `off` LUA_JIT=0, `def` default threshold, `thr0` LUA_JIT_THRESHOLD=0, `rN` thr0+LUA_JIT_T2REGS=N,
`exit` thr0+LUA_JIT_STRESS=exit, `tN` LUA_JIT_THRESHOLD=N.  Tier S (fuzz.sh,
mutate.sh; the knobs are ignored by binaries without tier S): `spec0`
thr0+LUA_JIT_SPEC_THRESHOLD=0, `specs1`/`specs7` spec0+LUA_JIT_SPEC_STRESS=1/7
(every k-th tier-S guard fails), `specx` spec0+LUA_JIT_STRESS=exit.

Steps (quick / `--full`):

| step | what |
|---|---|
| gate | `gate.sh`: builds the configs release and ltests (`--full` adds asan and hardstack). Runs each upstream `testes/*.lua` file in its own process (`suite.lua`, the same environment as all.lua) in modes off, thr0 and exit. Runs `stencilcheck.lua` on every config and `stencilrefs.lua` once. |
| rpalloc | `rpalloctest.c`: stress test of srpmalloc, the allocator of the `lua` executable, on its own (seeds 1 and 2; `--full` adds rpalloc-san: seed 3 under ASan+UBSan with sweep stride 8) |
| asynchook | `asynchook.c` (a host linked against the release build) runs `asynchook.lua` in modes off, def, thr0 and exit; the outputs must agree. It sets hooks the way a signal handler does: from inside an allocation that compiled code makes without polling the trap afterwards (SETLIST's array resize), and from SIGALRM. This covers the back-edge trap polls of tier 1 and tier 2, the hook tests of the prologue, RETURN0/RETURN1, the CALL intrinsics and the stress-mode exit stub (count hooks: no instruction the interpreter does not count before its next `updatetrap`), which no synchronous hook change reaches (a hook set by Lua code is always seen by the poll after the call that set it) |
| dumpcheck | runs the release build on every core and ext benchmark with `LUA_JIT_DUMP`, then `dumpcheck.lua` on the dump |
| diff | `diff.sh`: every `cases/*.lua`, LUA_JIT=0 against thr0 and exit of the same binary; diff-ltests: the same under the ltests build (lua_assert on, and the test library T: external strings) (`--full` adds diff-asan: the same under the asan build) |
| stockdiff | `stockdiff.sh`: every case under stock Lua against the release binary in modes off, def, thr0 and exit. This step catches runtime changes, which also show under LUA_JIT=0 |
| fuzz-* | `fuzz.sh --stock`: generated programs under stock Lua against modes off, def, thr0 and exit; the stock reference runs three times and a seed whose reference outputs differ is UNSTABLE (see fuzz.sh below). Generators: general (`fuzzgen.lua`), t2, call, table, str and spec (`fuzzgen_<gen>.lua`). Quick runs 500 seeds per generator (200 for str). `--full` runs 2000-5000 per generator, and adds modes t1, t7 and r0, r1, r2 for t2 (`rN`: thr0 with LUA_JIT_T2REGS=N, at most N tier-2 registers per class, so that regions keep most values typed in their slots). spec also runs the tier-S modes spec0, specs1, specs7 and specx. |
| mutate | `--full` only: `mutate.sh`, mutation testing of the guards (below) |

To rerun a failure narrowly, call the worker scripts directly. Each failure
line prints its rerun command.

- `gate.sh [--full] [--config c1,c2] [--mode m1,m2] [--file f1.lua,...] [--timeout S] [--src DIR] [--build] [-v]`.
  `--build` only builds.
  It snapshots `*.c *.h *.lua makefile testes/*.lua rpmalloc/` into `.build/<cfg>/` and rebuilds only when their hash changes.
  Each file runs in portable mode, with stdin a pipe, `ulimit -S -s 1100` and `timeout 60`.
  Logs go to `.build/logs/`. SKIP_TABLE in gate.sh lists hardstack api/coroutine/cstack/errors (>60 s) and hardstack memerr (fails upstream).
  Stencil objects must stay uninstrumented: the makefile compiles them with STENCIL_CFLAGS plus only the `-D/-U/-I` flags of CFLAGS.
- `diff.sh [--lua BIN] [--mode thr0,exit] [--out DIR] [CASE ...]`. Outputs go to `.build/diff/` (check.sh: `diff-ltests/`, `diff-asan/` for those builds). `cases/_harness.lua` runs each case 60 times and prints the first and last results.
- `stockdiff.sh [--lua BIN] [--stock BIN] [--mode off,def,thr0,exit] [CASE|FILE ...]`. Both binaries run as `lua`, under `env -i` with `LC_ALL=C`. Outputs go to `.build/stockdiff/`.
  Known GC-timing-sensitive case: `t2_deopt_tables`, which prints a dead temporary register through debug.getlocal.
- `fuzz.sh [--gen NAME] [--seeds A..B] [--n N] [--lua BIN] [--stock [BIN]] [--mode ...|none]`. The reference run has `timeout 5`, each mode `timeout 15` (so that load alone cannot fail a seed near the limit). A seed whose reference run times out is discarded.
  The program and the outputs of a failing seed stay in `.build/fuzz[-NAME]/`.
  Stability filter: the reference runs `FUZZ_REFRUNS` times (default 3), and stock Lua draws a new string-hash seed (time and ASLR) in every process.
  A seed whose reference outputs differ is reported as UNSTABLE, apart from FAILED: the generated program prints something that stock Lua itself does not fix, a generator bug to fix.
  So a FAILED line (DIFF or TIMEOUT) always means that the engine differs from the reference. `--mode none` runs only the reference runs (checks a generator for stability, fast).
  Rules for generators (all six follow them): print no address (`tostring` of a table or function, error messages with `0x...` unless stripped), no `pairs`/`next` order, no `#t` of a table that may have holes (stock Lua 5.5 picks the border with the per-process seed, `hash_search` in ltable.c: print whether the result is a border instead, as fuzzgen_table's `OL`, fuzzgen_spec's `LEN` and fuzzgen_t2's `BORDER` do), nothing that depends on time or on when the GC runs (`collectgarbage("count")`, `__gc` order, weak tables).
  The t2 generator (`fuzzgen_t2.lua`) writes functions with numeric loops, called 40 times with argument, upvalue and table types that change between calls. Loops with calls (other than math.floor/sqrt/abs through an upvalue or a local, which tier 2 computes inline under identity guards: `FLR`, `SQ`, `lf` and a callee chosen in the loop) or nests are rejected by tier 2, so they test rejection.

- `rpalloctest.c` tests srpmalloc (`rpmalloc/`) on its own:
  `cc -std=gnu99 -O2 -I. -o rpalloctest testes-jit/rpalloctest.c && ./rpalloctest SEED SECONDS [STRIDE]`.
  Random malloc/calloc/aligned/realloc (as `lua_Alloc` calls it)/free over every size class, the
  small/medium/large/huge limits and multi-MB blocks, each block filled with an address-derived pattern
  checked before every realloc and free; impossible sizes (near SIZE_MAX, calloc overflow) must fail;
  mapping failures injected through the config callbacks (the Nth request, for every N; random 2%;
  bursts) must surface as NULL with the allocator still usable; every mapping must be released by
  `rpmalloc_finalize`. check.sh builds it into `.build/rpalloctest-*`.

## Mutation testing (mutate.sh)

Every guard (and, in tier S, every kill rule) has a mutation point: a name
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
do, instead of saving more lucky catches.  All these checks must first pass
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
