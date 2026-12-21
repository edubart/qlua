# testes-jit: fast JIT gate and differential tests

All runs are parallel on CPUs 4-31 (`GATE_CPUS`), each under `timeout`; builds/outputs in `.build/` (gitignored).

| command | what | wall time (stock tree, warm) |
|---|---|---|
| `testes-jit/gate.sh` | configs release, ltests x modes off, thr0, exit; 30 testes files each | ~6 s (cold: +1 s build) |
| `testes-jit/gate.sh --full` | adds asan and hardstack (ltests + HARDSTACKTESTS) | ~10 s (cold: +3 s) |
| `testes-jit/diff.sh` | 101 cases in `cases/`, LUA_JIT=0 vs thr0 and exit | ~0.5 s |
| `testes-jit/stockdiff.sh` | every case under STOCK Lua 5.5.1 (`bench/.build/lua-stock`) vs `./lua` in modes off, def, thr0, exit (runtime changes too) | ~1.5 s |
| `testes-jit/fuzz.sh` | fuzzgen.lua seeds 1..200, LUA_JIT=0 vs thr0 and exit | ~0.2 s (3000 seeds: ~3 s) |
| `rpalloctest.c` | srpmalloc stress test (run by gate.sh, see below) | ~3 s per seed, alongside the gate |

Modes: `off` LUA_JIT=0, `thr0` LUA_JIT_THRESHOLD=0, `exit` thr0+LUA_JIT_STRESS=exit, `force` (thr0+LUA_JIT_FORCE=1).
diff.sh also has `recd1`/`recd3` (thr0+LUA_JIT_REC_DEPTH=1/3: native self-recursion materializes its frames at every depth, see ljit_rec.h).

**gate.sh** snapshots `*.c *.h *.lua makefile testes/*.lua rpmalloc/` of the tree into `.build/<cfg>/`.
It does a clean rebuild only when their hash (plus the make variables) changes.
Each testes file runs in its own process through `suite.lua`, in the same environment as all.lua:
portable mode, stdin a pipe, `ulimit -S -s 1100`, `timeout 60` (`--timeout S`).
Timeouts are reported as TIMEOUT. Output: config x mode matrix (passes, summed s, slowest file); exit 1 on failure.
- Narrow: `--config ltests --mode exit --file calls.lua,errors.lua`. `--file` also runs SKIP_TABLE files.
- Logs: `.build/logs/<cfg>.<mode>.<file>.log`, build logs `.build/logs/build-<cfg>.log`; `-v` prints failing tails.
- Validate on another tree: `--src DIR` (e.g. a `git archive HEAD` copy).
- Extra make variables per config: `GATE_MAKEVARS_<cfg>="VAR=val ..."`.
- Make variables used: release = none (-O2); ltests `TESTS=-DLUA_USER_H='"ltests.h"' -Og -g`;
  hardstack = ltests + `-DHARDSTACKTESTS`; asan `TESTS=-O1 -g -DLUAI_ASSERT -fsanitize=address,undefined ...`
  plus `MYLDFLAGS=-Wl,-E -fsanitize=...` (ASAN_OPTIONS=detect_leaks=0).
  TESTS ends up in CFLAGS. Stencil objects must stay UNINSTRUMENTED: the JIT makefile must
  compile stencils with STENCIL_CFLAGS + `$(filter -D% -U% -I%,$(CFLAGS))` only (spec section 2),
  so `-fsanitize`/`-O1`/`-g` never reach them. The runtime/helpers do get them.
- SKIP_TABLE (in gate.sh): hardstack api/coroutine/cstack/errors (>60 s), hardstack memerr (fails upstream).

**diff.sh** `[--lua BIN] [--mode thr0,exit] [case ...]` compares stdout+stderr+exit status of
every `cases/*.lua` (default binary `.build/release/lua`, built by gate.sh). `timeout 10` per run.
Rerun one case: `testes-jit/diff.sh --mode exit yield_arith`. Outputs: `.build/diff/<case>.<mode>`.
Hidden `--jit-bin BIN` runs the JIT modes with another binary. With it, diff.sh catches
design-semantics `mutant/` (tbc_dummy) and `mutant2/` (mm_savedpc, yield_arith TIMEOUT).
`cases/_harness.lua`: each case runs 60 times (JITDIFF_HOT); first and last results are printed.

**stockdiff.sh** `[--lua BIN] [--stock BIN] [--mode off,def,thr0,exit] [CASE ...]` compares every case
against STOCK Lua 5.5.1 (`bench/.build/lua-stock`, from `bench/build-engines.sh`) in four modes of the JIT binary
(off, default, thr0, exit); argv[0] is normalized.
Extra modes of stockdiff.sh and fuzz.sh: `tN` (LUA_JIT_THRESHOLD=N: regions entered at other iterations), `rdN`
(thr0 + LUA_JIT_REC_DEPTH=N: native recursion materialized every N frames), e.g. `--mode off,def,thr0,exit,t1,t7,rd1,rd120`. Runtime changes (they affect LUA_JIT=0 too) are only visible here.
`--gen NAME --seeds A..B` runs `fuzzgen_NAME.lua` programs instead (e.g. `--gen table`: constant-key caches, class
idiom, metatables changed mid-loop, odd keys, rehash, GC modes; about 1000 seeds in 10 s).
An ltests binary needs a stock binary built with ltests as reference (some upstream error messages differ there).

**fuzz.sh** `[--seeds A..B] [--n NSTMTS] [--lua BIN] [--mode ...]` generates terminating programs
(bounded loops, no recursion, strings capped) and runs each under `timeout 5`. A timeout in the reference run discards the seed.
Rerun one seed: `testes-jit/fuzz.sh --seeds 17..17`; the program and outputs stay in `.build/fuzz/`.
`--gen t2` uses `fuzzgen_t2.lua` instead: functions with tier-2 numeric loops (tests, breaks, gotos, array
reads/writes, upvalues) called 40 times with argument, upvalue and table types changing between calls.

**stockdiff.sh** `[--lua BIN] [--stock BIN] [--mode off,def,thr0,exit] [case|file ...]` compares stdout+stderr+exit
status of each case under the stock binary and under `./lua` (both run as `lua`, `env -i`, `LC_ALL=C`).
Outputs: `.build/stockdiff/<case>.{ref,<mode>}`.  Known GC-timing-sensitive case: `t2_deopt_tables`
(prints a dead temporary register through debug.getlocal; its value depends on when the GC clears the stack above top).
`fuzzgen_call.lua SEED [N]` generates call-shape programs (fixed/vararg/self/tail/method/`__call`/C/intrinsic
callees, adjustments, B=0 chains, pcall, coroutines yielding in callees, getinfo); run each under the stock
binary and `./lua` and compare.

**rpalloctest.c** tests srpmalloc (`rpmalloc/`, the allocator of the `lua` executable) on its own:
`cc -std=gnu99 -O2 -I. -o rpalloctest testes-jit/rpalloctest.c && ./rpalloctest SEED SECONDS [STRIDE]`.
Random malloc/calloc/aligned/realloc (as `lua_Alloc` calls it)/free over every size class, the
small/medium/large/huge limits and multi-MB blocks, each block filled with an address-derived pattern
checked before every realloc and free; impossible sizes (near SIZE_MAX, calloc overflow) must fail;
mapping failures injected through the config callbacks (the Nth request, for every N; random 2%;
bursts) must surface as NULL with the allocator still usable; every mapping must be released by
`rpmalloc_finalize`. gate.sh builds it into `.build/rpalloctest-*` and runs seeds 1 and 2 (`--full`:
also seed 3 under ASan+UBSan, sweep stride 8); logs `.build/logs/rpalloctest-*.log`.

## Machine-code verifiers

- `stencilcheck.lua HEADER.h base:OBJ.o ...` (run by `gate.sh` on every
  built config, ~1 s): proves that the stencils ljitgen re-laid out and
  packed into `ljit_stencils.h` are the programs GCC compiled.  Decodes
  the objects (`objdump -d`) and the generated code blob (`objdump -D -b
  binary`) and checks a bisimulation from the entry (same non-branch
  bytes and relocations, same conditions or inverted ones with swapped
  successors, same holes), instruction boundaries at the main/cold split,
  `tail_hole`, rodata placement, and no unrelocated PC-relative operand
  in moved code.  Every stencil is read through the shared code/relocation
  storage, so sharing is checked too.  Seeded ljitgen bugs (wrong
  condition, off-by-one displacement, dropped relocation, wrong tail,
  wrong sharing key) all fail it.
- `dumpcheck.lua DIR` checks code dumped with `LUA_JIT_DUMP=DIR` (files
  `<pid>-<n>.bin/.txt`): item and cold-part boundaries, NOP-only loop
  padding, every direct jump/call landing in its own item, at an item
  start, on a helper or a veneer, and RIP-relative operands.  Slow on big
  corpora (one objdump per function): sample.
