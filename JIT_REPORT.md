# JIT report

A copy-and-patch method JIT for Lua 5.5 on amd64 Linux, built with GCC. No tracing, no assembler at run time, no library dependencies.

## Where it stands (2026-12-22)

Geomeans of wall time on an i9-14900K; above 1 means faster.

| programs | JIT vs stock Lua 5.5.1 | JIT vs LuaJIT 2.1 | interpreter vs stock |
|:---|---:|---:|---:|
| core (12) | 4.23 | 0.87 | 1.15 |
| ext (20) | 2.85 | 0.75 | 1.20 |
| validation (12), never tuned against | 2.14 | 0.78 | 1.21 |
| **these 44** | **2.94** | **0.79** | 1.19 |
| fresh (10) | 2.43 | 0.77 | |
| sealed (10), never read | 2.59 | 0.85 | |

The goal, 1.0x LuaJIT, is not reached. LuaJIT's own times vary by a few percent between runs; earlier runs of nearly the same code gave 0.77. Per program: `bench/results/current.md`.

- Level with LuaJIT or ahead: binarytrees, closures, heapsort, json, csv, minivm, queens, rbtree, wordfreq, exprparser, gamelogic, inventory, observer, pathfinding.
- Numeric code runs about 2.2 times LuaJIT's instructions: array access (size, tag, index, load) is 23% of ours, code outside regions 28%.
- Object and text programs spend about half of their cycles in C: strings, tables, allocation, garbage collection.
- Furthest behind: raytrace (temporary objects through metamethods), fib, bounce, towers (calls).

## Goal and rules

- Match or beat LuaJIT's geomean on a broad set of programs. Fast numeric code in general (nbody, mandelbrot, matmul, bigint) is a goal of its own.
- Correctness, then efficiency, then simplicity. Between two solutions that do about equally well, the simpler one wins.
- Machine code comes from stencils compiled by GCC at build time; machine-specific code stays in few files, so that arm64 and riscv64 can follow.
- Every mechanism earns its size. General mechanisms are preferred, and a change needs a gain on programs it was not tuned on. Exceptions are the owner's decision (table facts and array items were one).
- Behaviour equals stock Lua, with errors, hooks, the debug API and the collector. Every guard has a test that fails without it.
- Validation and sealed programs are never read, profiled or tuned against.

## How it works

- **Tier 1** (`ljit.c`, `ljit_r_*.c`, `ljit_s_*.c`): every bytecode becomes a stencil; values stay on the Lua stack. Inline caches for string keys and classes, inline array access, common library functions without a C frame.
- **Tier 2** (`ljit_r_tr.c`, `ljit_s_t2.c`, `ljit_s_tm.c`): compiles regions, that is loops, loop nests and function bodies, with any opcode.
  - Numbers and table pointers are in registers, chosen for the whole region.
  - An opcode without a register form runs its tier-1 stencil and comes back.
  - Small Lua functions are inlined.
  - What is known about a table (layout, field types, floats in an array) or a function is checked once per path.
  - A check that keeps failing compiles another version of the region with the type seen, and goes on there. Only the place that failed gets less typed. Nothing is recompiled or thrown away.
- **Generator** (`ljitgen.lua`): turns GCC's object files into tables at build time and lays each stencil out again, hot path first.
- **Allocator**: the `lua` executable uses srpmalloc (`rpmalloc/`), single-threaded. `liblua.a` keeps the C library's. `make RPMALLOC=0` builds without it.
- `make JIT=0` builds the plain interpreter.

Rules for changes in tier 2:

- Every way into region code passes `tr_room`, which looks whether the inlined functions still exist (`emitentry`).
- A builtin compiled inside a region must not write a table, and a stencil that resizes an array without leaving the region must call `nofacts`. The self-check does not notice a violation.
- Compare a removal on the small loops too (`bench/loops.sh`): the large programs do not show what ordinary loops lose.

## Difference from stock Lua

`git diff master` over Lua's own files: about +270 / -5 lines in 14 files. The largest are `makefile` (+100) and `lvm.c` (+81: entry, return and back-edge hooks). With `LUA_USE_JIT` undefined the `.c` files give the same tokens as stock, except for one GCC attribute on `luaV_execute`.

Known differences in behaviour:

- `collectgarbage("count")` is 16 bytes higher per function prototype, in every mode.
- A hook installed asynchronously (from a signal handler) may be noticed a few instructions late, never early. Accepted by the owner. Hooks set with `debug.sethook` match stock exactly.
- The `lua` executable's allocator must not be called from a second thread.
- A nesting level Lua to C to Lua needs 40-120 bytes more C stack.

## Correctness

`testes-jit/check.sh` (about 2 minutes) and `check.sh --full` (about 8). The full check has:

- the upstream suite with everything compiled, with an exit after every instruction and with the JIT off, also with assertions, sanitizers and a stack that moves at every chance;
- about 250 cases compared with stock Lua, and about 23,000 generated programs from eight generators;
- mutation testing: each of the 278 guards and decisions is removed once, and a test must notice (two are known not to matter);
- a self-check of the region compiler against a second model of registers and slots;
- a verifier of the machine code against what GCC produced.

Independent reviewers found what these checks had passed, each time after a large change: six bugs in the region compiler, a crash after a hook had yielded, a call into a freed function, a loop counter changed to a float by `debug.setlocal`. All are fixed and have a case. **A large change needs such a review.**

Final verification, still to do:

- 50,000 or more programs per generator, mostly `reg`, `t2` and `items`, also with 1 and 2 registers (`LUA_JIT_T2REGS`).
- The same with the cost rule off (`TR_MINGAIN 0`), under the address sanitizer and with the moving stack.
- Hooks from signals beyond the present test; the thread sanitizer over several states.
- Arrays above 2^24 items; a host that defines `luai_userstateyield`; borders of the allocator's size classes; failing allocations inside the compiler.
- One last review of the whole.

## What was tried and left out

| idea | result |
|:---|:---|
| pure lazy block versioning | registers chosen block by block cost known numeric programs 19% (mandelbrot 91%); whole-region registers with versions were built instead |
| a tier with facts but values in memory ("tier S") | +1% for 2,300 lines |
| a cache for `obj:method()` | nothing on unseen programs; 323 lines, and replacing a method gets slow |
| passing results to the next instruction in a register | regions do its work |
| `ipairs` loops inside regions | two programs gain 4-15%, others lose up to 1%; 245 lines |
| cheaper calls and returns | at most 1% |
| more registers, loads straight into them, no polls in loops | under 1% |
| native recursion, call inlining for one program each | removed: helped fib and spectralnorm only |
| edits to Lua's string library | about 4% on two programs; too far from upstream |
| operators on objects without a C call | not tried: up to 12-17% on raytrace, high risk |

What each remaining mechanism is worth, in % more cycles over 42 programs without it: versions by type 18, class lookup 7, table pointers in registers 6, caches for string keys 6, field access in regions 4, inlining 3, function bodies 3, inline `FORPREP` 3, loop nests 2, upvalues in registers 2; the others below 2.

Small mechanisms that matter to one program each, kept for now: second cache way (eventsim 8-10%), inline varargs (closures 10%), inline tail call (scriptlang 6%), self-call path (fib 3%), upvalues of inlined closures (sunclock 10%).

## Next

1. Final verification (above).
2. Backends for arm64 and riscv64. The stencil sources compile for both with small shims; GCC 16 has no `preserve_none` on riscv64.

Open decision: whether the allocator stays single-threaded by default, gets a lock, or becomes optional.
