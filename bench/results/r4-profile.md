## Cycle attribution (qlua-jit, % of user-mode cycles)

| bench | behind LJ | interp | t1.call | t1.table | t1.arith | t1.move | t1.other | t2 | jit.other | helpers | compiler | gc | alloc | table | string | strlib | ccall | libs | libc | other |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| core/binarytrees | 0.00 | . | 10 | 14 | 4 | 11 | . | . | 1 | . | . | 23 | 9 | 11 | . | . | . | . | . | 18 |
| core/closures | 0.00 | . | 31 | 11 | 20 | 12 | . | . | . | 3 | . | 9 | 2 | 2 | . | . | 1 | . | 1 | 8 |
| core/fannkuch | 0.28 | . | . | 30 | 19 | 4 | . | 45 | . | . | . | . | . | . | . | . | . | . | . | 1 |
| core/fib | 0.64 | . | 40 | . | 19 | 39 | . | . | . | . | . | . | . | . | . | . | . | . | . | 1 |
| core/heapsort | 0.19 | . | 5 | 52 | 18 | 21 | . | . | 1 | . | . | 1 | . | 1 | . | . | . | . | 1 | 1 |
| core/json | 0.06 | . | 7 | 8 | 2 | 5 | . | . | . | 2 | . | 3 | 1 | 6 | 7 | 19 | 21 | 2 | 11 | 6 |
| core/mandelbrot | 0.20 | . | . | . | 5 | 1 | . | 92 | . | . | . | . | . | . | . | . | . | . | . | 1 |
| core/nbody | 0.77 | . | 11 | 32 | 53 | 2 | . | . | . | . | . | . | . | . | . | . | . | . | . | 1 |
| core/richards | 0.52 | . | 27 | 61 | 5 | 2 | . | 2 | . | 1 | . | . | . | . | . | . | 1 | . | . | 1 |
| core/sieve | 0.42 | . | . | 9 | 6 | . | . | 73 | 2 | . | . | . | . | 4 | . | . | . | . | 6 | . |
| core/spectralnorm | 0.85 | . | 20 | 6 | 65 | 8 | . | . | . | . | . | . | . | . | . | . | . | . | . | . |
| core/strings | 0.38 | 1 | 4 | 12 | 5 | 1 | . | . | . | 1 | . | 1 | . | 1 | 11 | 30 | 20 | 2 | 5 | 5 |
| ext/base64 | 0.37 | . | 6 | 3 | 11 | 3 | . | . | . | 5 | . | 13 | 1 | 8 | 16 | . | 23 | 2 | 2 | 6 |
| ext/bigint | 0.46 | . | 39 | 12 | 34 | 7 | . | . | . | . | . | 2 | . | 3 | . | . | . | . | 1 | 2 |
| ext/bounce | 0.82 | . | 11 | 49 | 33 | 6 | . | . | . | . | . | . | . | . | . | . | . | . | . | 1 |
| ext/coroutines | 0.51 | 2 | 5 | 9 | 11 | 4 | . | 1 | . | 5 | . | . | . | 6 | . | . | 33 | 14 | 4 | 4 |
| ext/csv | 0.28 | . | 4 | 12 | 3 | 1 | . | . | . | 2 | . | 4 | 1 | 7 | 13 | 19 | 13 | 1 | 13 | 6 |
| ext/deltablue | 0.61 | . | 10 | 27 | 2 | 2 | . | . | . | 3 | . | 5 | 1 | 18 | 1 | . | 19 | 2 | 2 | 8 |
| ext/eventsim | 0.16 | . | 14 | 41 | 12 | 6 | . | . | . | 1 | . | 11 | 1 | 9 | . | . | . | 2 | . | 3 |
| ext/funcs | 0.63 | 1 | 11 | 10 | 5 | 6 | . | . | . | 3 | . | 6 | 5 | 17 | 1 | 1 | 18 | 2 | 1 | 14 |
| ext/havlak | 0.41 | . | 2 | 15 | 3 | 1 | . | . | . | 4 | . | 21 | 2 | 26 | . | . | 12 | 1 | 1 | 11 |
| ext/lcs | 0.52 | . | 9 | 25 | 10 | 5 | . | . | . | 3 | . | 3 | 1 | 7 | 5 | . | 15 | 4 | 1 | 12 |
| ext/listrec | 0.31 | . | 14 | 32 | 6 | 8 | . | . | . | 2 | . | 14 | 3 | 8 | . | . | 5 | . | . | 7 |
| ext/lzw | 0.06 | . | 4 | 18 | 4 | 2 | 1 | . | . | 2 | . | 10 | . | 7 | 28 | . | 7 | 1 | 7 | 9 |
| ext/matmul | 0.63 | . | . | 20 | 23 | . | . | 53 | . | . | . | 1 | . | 1 | . | . | . | . | . | 1 |
| ext/minivm | 0.54 | 39 | 9 | 20 | 2 | 1 | . | . | . | 3 | . | . | . | 13 | . | . | . | . | . | 12 |
| ext/queens | 0.00 | . | 3 | 35 | 24 | 37 | . | . | . | . | . | . | . | . | . | . | . | . | . | 1 |
| ext/raytrace | 0.83 | 2 | 11 | 28 | 13 | 3 | . | . | . | 2 | 1 | 7 | 2 | 6 | 2 | . | 11 | 1 | 2 | 10 |
| ext/rbtree | 0.20 | . | 3 | 57 | 13 | 2 | . | . | . | . | . | 5 | . | 2 | . | . | . | . | . | 17 |
| ext/template | 0.46 | . | 3 | 8 | 4 | 1 | . | . | . | 1 | . | 16 | 1 | 4 | 8 | 11 | 16 | . | 16 | 9 |
| ext/towers | 0.60 | . | 28 | 62 | 6 | 3 | . | . | . | . | . | . | . | . | . | . | . | . | . | 1 |
| ext/wordfreq | 0.12 | 2 | 4 | 15 | 10 | 2 | . | . | . | 2 | . | 3 | 1 | 3 | 9 | 15 | 23 | 2 | 5 | 4 |

Columns (categories under 0.5% everywhere are left out; '.' = under 0.5%):

- `interp`: interpreter loop (luaV_execute: code never compiled, and exits)
- `t1.call`: tier-1 code: calls/returns (CALL, RETURN*, TAILCALL, VARARG*)
- `t1.table`: tier-1 code: table access (GET*/SET*, SELF, NEWTABLE, SETLIST, LEN)
- `t1.arith`: tier-1 code: arithmetic, compare, tests, jumps and loops
- `t1.move`: tier-1 code: moves, loads, upvalues
- `t1.other`: tier-1 code: other (CLOSURE, CONCAT, CLOSE, probes, ...)
- `t2`: tier-2 region code
- `jit.other`: JIT code that is in no dump (freed or unknown)
- `helpers`: JIT slow-path helpers (luaJ_h_*) and entry/exit/intrinsics
- `compiler`: the JIT compiler itself
- `gc`: garbage collector (lgc.c)
- `alloc`: memory allocation (lmem.c, l_alloc, libc malloc family)
- `table`: table implementation (ltable.c)
- `string`: string creation and interning (lstring.c)
- `strlib`: string library and pattern matching (lstrlib.c)
- `ccall`: C calls and C API (ldo.c, lapi.c, lauxlib.c but l_alloc)
- `libs`: other libraries (lbaselib, ltablib, lmathlib, ..., libm)
- `libc`: libc outside malloc (memcpy, strtod, printf, ...)
- `other`: everything else (rest of lvm.c, ltm.c, lobject.c, ld.so, ...)
- `behind LJ` = 1 - luajit/qlua-jit from the reference results (the share of qlua-jit's time it would have to lose to tie LuaJIT; 0 = ahead).

### Per suite (mean share over its benchmarks, %)

| suite | n | interp | t1.call | t1.table | t1.arith | t1.move | t1.other | t2 | jit.other | helpers | compiler | gc | alloc | table | string | strlib | ccall | libs | libc | other |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| core | 12 | 0.1 | 12.9 | 19.5 | 18.5 | 8.9 | 0.0 | 17.6 | 0.4 | 0.6 | 0.1 | 3.1 | 1.0 | 2.2 | 1.5 | 4.1 | 3.6 | 0.3 | 2.0 | 3.6 |
| ext | 20 | 2.3 | 9.6 | 24.8 | 11.4 | 4.9 | 0.1 | 2.7 | 0.2 | 2.0 | 0.2 | 6.0 | 1.0 | 7.3 | 4.2 | 2.3 | 9.8 | 1.6 | 2.8 | 6.9 |

### Opportunity ranking

Score of a category = sum over benchmarks of (its share of the benchmark's cycles) x (behind LJ). Categories that cost time in many programs that are behind LuaJIT rank first. 'programs' = benchmarks behind LuaJIT where the category has >= 5% of the cycles.

| rank | category | score | programs | top contributors |
|---:|:---|---:|---:|:---|
| 1 | t1.table | 3.03 | 26 | ext/bounce 0.40, ext/towers 0.37, core/richards 0.32 |
| 2 | t1.arith | 2.29 | 18 | core/spectralnorm 0.56, core/nbody 0.41, ext/bounce 0.27 |
| 3 | t1.call | 1.61 | 17 | core/fib 0.26, ext/bigint 0.18, core/spectralnorm 0.17 |
| 4 | t2 | 0.96 | 4 | ext/matmul 0.34, core/sieve 0.30, core/mandelbrot 0.18 |
| 5 | ccall | 0.96 | 13 | ext/coroutines 0.17, ext/deltablue 0.12, ext/funcs 0.11 |
| 6 | t1.move | 0.69 | 10 | core/fib 0.25, core/spectralnorm 0.07, ext/bounce 0.05 |
| 7 | table | 0.68 | 13 | ext/deltablue 0.11, ext/funcs 0.11, ext/havlak 0.11 |
| 8 | other | 0.64 | 14 | ext/funcs 0.09, ext/raytrace 0.08, ext/minivm 0.06 |
| 9 | gc | 0.46 | 9 | ext/havlak 0.08, ext/template 0.07, ext/raytrace 0.06 |
| 10 | libc | 0.26 | 6 | ext/template 0.07, ext/csv 0.04, core/sieve 0.02 |
| 11 | string | 0.26 | 7 | ext/base64 0.06, core/strings 0.04, ext/csv 0.04 |
| 12 | strlib | 0.26 | 5 | core/strings 0.12, ext/csv 0.05, ext/template 0.05 |
| 13 | interp | 0.25 | 1 | ext/minivm 0.21, ext/raytrace 0.02, ext/coroutines 0.01 |
| 14 | helpers | 0.18 | 0 | ext/coroutines 0.03, ext/raytrace 0.02, ext/funcs 0.02 |
| 15 | libs | 0.15 | 1 | ext/coroutines 0.07, ext/lcs 0.02, ext/funcs 0.01 |
| 16 | alloc | 0.10 | 0 | ext/funcs 0.03, ext/raytrace 0.02, ext/havlak 0.01 |
| 17 | jit.other | 0.03 | 0 | core/sieve 0.01 |
| 18 | compiler | 0.02 | 0 | ext/raytrace 0.01 |

### Tier-1 hot opcodes and tier-2 regions (LUA_JIT_STATS=1 run)

| bench | top 5 opcodes by tier-1 executions (M) | tier 2 | rejected loops (reason: lines) |
|:---|:---|:---|:---|
| core/binarytrees | MOVE 16.1, RETURN1 12.9, CALL 12.9, GETUPVAL 12.8, GETI 9.6 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| core/closures | MOVE 22.7, GETUPVAL 21.0, CALL 15.0, FORLOOP 12.9, RETURN1 12.7 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| core/fannkuch | ADDI 19.0, SETTABLE 13.8, GETTABLE 13.6, JMP 12.6, LOADI 11.7 | candidates 4, compiled 4, rejected 0, entries 7060785 | - |
| core/fib | RETURN1 29.9, LTI 29.9, CALL 29.9, GETUPVAL 29.9, ADDI 29.9 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| core/heapsort | GETUPVAL 37.4, GETTABLE 33.4, LT 31.3, ADDI 13.9, MOVE 13.8 | candidates 1, compiled 0, rejected 1, entries 0 | too many values: 18 |
| core/json | MOVE 13.8, CALL 7.7, GETUPVAL 7.2, ADDI 6.6, EQI 4.2 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| core/mandelbrot | MUL 1.9, LOADF 1.8, ADD 1.8, ADDI 0.6, LOADI 0.5 | candidates 1, compiled 1, rejected 0, entries 462383 | - |
| core/nbody | MUL 47.2, GETFIELD 36.7, ADD 22.7, SETFIELD 21.0, SUB 21.0 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| core/richards | GETFIELD 28.0, SETFIELD 11.0, TEST 9.7, SELF 9.7, CALL 6.9 | candidates 2, compiled 2, rejected 0, entries 99919 | - |
| core/sieve | FORLOOP 15.1, SETTABLE 15.1, MUL 0.0, GETTABLE 0.0, ADDI 0.0 | candidates 3, compiled 3, rejected 0, entries 3963 | - |
| core/spectralnorm | ADD 62.2, MOVE 41.5, ADDI 41.5, MUL 41.5, FORLOOP 20.8 | candidates 2, compiled 2, rejected 0, entries 5 | - |
| core/strings | MOVE 9.1, ADDI 7.9, CALL 6.2, GETTABUP 5.8, GETFIELD 5.8 | candidates 1, compiled 0, rejected 1, entries 0 | non-numeric operand: 44 |
| ext/base64 | GETUPVAL 17.5, CALL 7.7, MODK 7.7, MULK 5.6, GETTABLE 5.6 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| ext/bigint | GETUPVAL 44.3, ADD 25.3, GETTABLE 25.3, MUL 23.7, FORLOOP 15.2 | candidates 2, compiled 2, rejected 0, entries 142 | - |
| ext/bounce | GETFIELD 50.5, GETUPVAL 33.6, SETFIELD 21.2, MUL 21.0, ADD 21.0 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| ext/coroutines | GETFIELD 13.3, GETUPVAL 11.2, CALL 7.2, MOVE 5.1, SETFIELD 4.0 | candidates 2, compiled 1, rejected 1, entries 31296 | too many values: 87 |
| ext/csv | MOVE 6.5, CALL 5.8, ADDI 3.9, SELF 3.8, GETUPVAL 3.0 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| ext/deltablue | GETFIELD 20.2, CALL 7.2, SELF 5.8, GETUPVAL 5.3, EQ 5.2 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| ext/eventsim | GETFIELD 29.3, GETTABLE 10.7, LT 10.7, CALL 9.0, GETUPVAL 7.5 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| ext/funcs | GETUPVAL 11.7, CALL 7.5, MOVE 6.6, VARARG 4.2, LOADI 3.1 | candidates 1, compiled 0, rejected 1, entries 0 | non-numeric operand: 30 |
| ext/havlak | GETFIELD 5.0, GETTABLE 3.7, MOVE 3.4, SETTABLE 3.3, GETUPVAL 3.2 | candidates 1, compiled 1, rejected 0, entries 64 | - |
| ext/lcs | ADDI 20.2, GETTABLE 18.2, MOVE 12.9, CALL 11.6, FORLOOP 11.6 | candidates 2, compiled 2, rejected 0, entries 134 | - |
| ext/listrec | GETFIELD 37.7, EQK 37.0, JMP 17.1, MOVE 15.3, GETUPVAL 8.1 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| ext/lzw | MOVE 16.5, GETUPVAL 6.0, GETTABLE 5.5, CALL 4.9, FORLOOP 4.3 | candidates 1, compiled 1, rejected 0, entries 100 | - |
| ext/matmul | GETTABLE 29.0, FORLOOP 10.1, ADD 9.5, MUL 9.4, SETTABLE 0.6 | candidates 5, compiled 2, rejected 3, entries 177030 | conflict: 26; non-numeric operand: 43,75 |
| ext/minivm | GETFIELD 27.0, GETTABLE 11.0, ADDI 10.2, CALL 9.8, MOVE 7.6 | candidates 1, compiled 1, rejected 0, entries 64 | - |
| ext/queens | GETUPVAL 63.1, ADD 35.3, GETTABLE 26.7, TEST 26.7, FORLOOP 17.6 | candidates 2, compiled 2, rejected 0, entries 157 | - |
| ext/raytrace | GETFIELD 22.1, MUL 8.6, MOVE 6.2, SUB 5.3, CALL 4.9 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| ext/rbtree | GETFIELD 36.6, LT 19.0, EQ 14.7, JMP 11.6, MOVE 6.3 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| ext/template | CALL 4.3, MOVE 4.1, GETTABLE 2.6, EQK 2.6, LEN 1.9 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| ext/towers | GETFIELD 24.3, MOVE 18.3, CALL 12.2, SELF 12.2, SETFIELD 9.1 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| ext/wordfreq | GETUPVAL 15.1, GETTABLE 6.6, ADDI 5.4, RETURN1 5.1, CALL 5.0 | candidates 0, compiled 0, rejected 0, entries 0 | - |
