# testes-jit: JIT tests

One entry point:

| command | what | wall time |
|---|---|---|
| `testes-jit/check.sh` | quick check, run after every change | ~30 s (cold build: +5 s) |
| `testes-jit/check.sh --full` | before a commit or merge | ~2-3 min |

It prints one PASS/FAIL line per step and exits non-zero if any step failed.
Logs are in `.build/check/<step>.log`; every failing step names its log and the
first failing items. Every Lua process runs under `timeout`. Everything runs in
parallel on CPUs 16-31 (`GATE_CPUS`). Builds and outputs are in `.build/`
(gitignored). It needs the stock Lua 5.5.1 binary `bench/.build/lua-stock`;
if that is missing, check.sh builds it with `bench/build-engines.sh`.

Modes: `off` LUA_JIT=0, `def` default threshold, `thr0` LUA_JIT_THRESHOLD=0,
`exit` thr0+LUA_JIT_STRESS=exit, `tN` LUA_JIT_THRESHOLD=N.

Steps (quick / `--full`):

| step | what |
|---|---|
| gate | `gate.sh`: builds the configs release and ltests (`--full` adds asan and hardstack). Runs each upstream `testes/*.lua` file in its own process (`suite.lua`, the same environment as all.lua) in modes off, thr0 and exit. Runs `stencilcheck.lua` on every config and `stencilrefs.lua` once. |
| pool | `pooltest.c` linked against the release build: checks of the allocator pool that Lua code cannot reach (`--full` also runs `pooltest all`) |
| asynchook | `asynchook.c` (a host linked against the release build) runs `asynchook.lua` in modes off, def, thr0 and exit; the outputs must agree. It sets hooks the way a signal handler does: from inside an allocation that compiled code makes without polling the trap afterwards (SETLIST's array resize), and from SIGALRM. This covers the back-edge trap polls of tier 1 and tier 2, the hook tests of the prologue, RETURN0/RETURN1 and the CALL intrinsics, which no synchronous hook change reaches (a hook set by Lua code is always seen by the poll after the call that set it) |
| dumpcheck | runs the release build on every core and ext benchmark with `LUA_JIT_DUMP`, then `dumpcheck.lua` on the dump |
| diff | `diff.sh`: every `cases/*.lua`, LUA_JIT=0 against thr0 and exit of the same binary; diff-ltests: the same under the ltests build (lua_assert on, and the test library T: external strings) (`--full` adds diff-asan: the same under the asan build) |
| stockdiff | `stockdiff.sh`: every case under stock Lua against the release binary in modes off, def, thr0 and exit. This step catches runtime changes, which also show under LUA_JIT=0 |
| fuzz-* | `fuzz.sh --stock`: generated programs under stock Lua against modes off, def, thr0 and exit. Generators: general (`fuzzgen.lua`), t2, call, table and str (`fuzzgen_<gen>.lua`). Quick runs 500 seeds per generator (200 for str). `--full` runs 2000-5000 per generator, and adds modes t1 and t7 for t2. |

To rerun a failure narrowly, call the worker scripts directly. Each failure
line prints its rerun command.

- `gate.sh [--full] [--config c1,c2] [--mode m1,m2] [--file f1.lua,...] [--timeout S] [--src DIR] [-v]`.
  It snapshots `*.c *.h *.lua makefile testes/*.lua` into `.build/<cfg>/` and rebuilds only when their hash changes.
  Each file runs in portable mode, with stdin a pipe, `ulimit -S -s 1100` and `timeout 60`.
  Logs go to `.build/logs/`. SKIP_TABLE in gate.sh lists hardstack api/coroutine/cstack/errors (>60 s) and hardstack memerr (fails upstream).
  Stencil objects must stay uninstrumented: the makefile compiles them with STENCIL_CFLAGS plus only the `-D/-U/-I` flags of CFLAGS.
- `diff.sh [--lua BIN] [--mode thr0,exit] [CASE ...]`. Outputs go to `.build/diff/`. `cases/_harness.lua` runs each case 60 times and prints the first and last results.
- `stockdiff.sh [--lua BIN] [--stock BIN] [--mode off,def,thr0,exit] [CASE|FILE ...]`. Both binaries run as `lua`, under `env -i` with `LC_ALL=C`. Outputs go to `.build/stockdiff/`.
  Known GC-timing-sensitive case: `t2_deopt_tables`, which prints a dead temporary register through debug.getlocal.
- `fuzz.sh [--gen NAME] [--seeds A..B] [--n N] [--lua BIN] [--stock [BIN]] [--mode ...]`. The reference run has `timeout 5`, each mode `timeout 15` (so that load alone cannot fail a seed near the limit). A seed whose reference run times out is discarded.
  The program and the outputs of a failing seed stay in `.build/fuzz[-NAME]/`.
  The t2 generator (`fuzzgen_t2.lua`) writes functions with numeric loops, called 40 times with argument, upvalue and table types that change between calls. Loops with calls or nests are rejected by tier 2, so they test rejection.

## Machine-code verifiers

- `stencilcheck.lua HEADER.h base:OBJ.o ...` proves that the stencils ljitgen
  re-laid out and packed into `ljit_stencils.h` are the programs GCC compiled.
  It decodes the objects (`objdump -d`) and the generated code blob, then checks
  a bisimulation from the entry: the same non-branch bytes and relocations,
  the same conditions or inverted ones with swapped successors, and the same
  holes. It also checks the main/cold split, `tail_hole`, rodata placement,
  that no PC-relative operand in moved code is left unrelocated, and the
  shared code/relocation storage.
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
