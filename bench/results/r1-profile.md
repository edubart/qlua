## Cycle attribution (qlua-jit, % of user-mode cycles)

| bench | behind LJ | interp | t1.call | t1.table | t1.arith | t1.move | t2 | jit.other | helpers | compiler | gc | alloc | table | string | strlib | ccall | libs | libc | other |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| core/binarytrees | 0.00 | . | 10 | 14 | 4 | 12 | . | . | . | . | 21 | 9 | 11 | . | . | . | . | . | 18 |
| core/closures | 0.11 | . | 29 | 14 | 19 | 11 | . | . | 2 | . | 7 | 2 | 2 | . | . | 4 | 1 | 1 | 8 |
| core/fannkuch | 0.28 | . | . | 30 | 17 | 5 | 47 | . | . | . | . | . | . | . | . | . | . | . | 1 |
| core/fib | 0.67 | . | 39 | . | 17 | 42 | . | . | . | . | . | . | . | . | . | . | . | . | 1 |
| core/heapsort | 0.19 | . | 5 | 51 | 19 | 20 | . | 1 | . | . | 1 | . | 1 | . | . | . | . | . | 1 |
| core/json | 0.10 | . | 6 | 8 | 2 | 5 | . | . | 2 | . | 3 | 1 | 6 | 6 | 20 | 22 | 1 | 11 | 6 |
| core/mandelbrot | 0.20 | . | . | . | 5 | 1 | 92 | . | . | . | . | . | . | . | . | . | . | . | 1 |
| core/nbody | 0.77 | . | 12 | 31 | 54 | 2 | . | . | . | . | . | . | . | . | . | . | . | . | 1 |
| core/richards | 0.51 | . | 26 | 62 | 5 | 2 | 2 | . | 1 | . | . | . | . | . | . | 1 | . | . | 1 |
| core/sieve | 0.41 | . | . | 8 | 6 | . | 75 | 2 | . | . | . | . | 4 | . | . | . | . | 5 | . |
| core/spectralnorm | 0.87 | . | 22 | 6 | 64 | 8 | . | . | . | . | . | . | . | . | . | . | . | . | . |
| core/strings | 0.45 | 1 | 3 | 13 | 3 | 1 | . | . | 1 | . | 1 | . | 1 | 10 | 28 | 26 | 1 | 5 | 4 |
| ext/base64 | 0.41 | . | 5 | 3 | 13 | 3 | . | . | 4 | . | 12 | 1 | 8 | 13 | 1 | 27 | 2 | 2 | 5 |
| ext/bigint | 0.47 | . | 38 | 13 | 32 | 9 | . | . | . | . | 2 | . | 3 | . | . | . | . | 1 | 1 |
| ext/bounce | 0.82 | . | 11 | 52 | 31 | 5 | . | . | . | . | . | . | . | . | . | . | . | . | 1 |
| ext/coroutines | 0.51 | 3 | 5 | 9 | 11 | 4 | 1 | . | 6 | 1 | . | . | 6 | . | . | 32 | 14 | 4 | 3 |
| ext/csv | 0.34 | . | 2 | 11 | 3 | 1 | . | . | 1 | . | 4 | 1 | 5 | 11 | 21 | 19 | 1 | 13 | 6 |
| ext/deltablue | 0.61 | . | 11 | 28 | 3 | 1 | . | . | 3 | . | 5 | 1 | 18 | 1 | . | 19 | 2 | 2 | 8 |
| ext/eventsim | 0.14 | . | 14 | 42 | 11 | 6 | . | . | 1 | . | 10 | 1 | 9 | . | . | 1 | 2 | . | 4 |
| ext/funcs | 0.66 | 1 | 10 | 10 | 4 | 6 | . | . | 3 | . | 4 | 5 | 15 | 1 | 1 | 22 | 2 | 1 | 14 |
| ext/havlak | 0.37 | . | 2 | 15 | 2 | 1 | . | . | 4 | . | 17 | 3 | 28 | . | . | 12 | 1 | 1 | 12 |
| ext/lcs | 0.60 | . | 4 | 21 | 9 | 7 | . | . | 1 | . | 2 | . | 7 | 5 | 2 | 26 | 3 | 1 | 9 |
| ext/listrec | 0.33 | . | 13 | 28 | 5 | 7 | . | . | 2 | . | 17 | 3 | 10 | . | . | 6 | . | . | 7 |
| ext/lzw | 0.21 | . | 1 | 14 | 4 | 1 | . | . | 1 | . | 8 | . | 6 | 27 | 1 | 15 | 1 | 8 | 11 |
| ext/matmul | 0.62 | . | . | 20 | 23 | . | 52 | . | . | . | 1 | . | 1 | . | . | . | . | . | 1 |
| ext/minivm | 0.55 | 39 | 10 | 20 | 2 | 1 | . | . | 3 | . | . | . | 13 | . | . | . | . | . | 11 |
| ext/queens | 0.00 | . | 2 | 35 | 23 | 40 | . | . | . | . | . | . | . | . | . | . | . | . | . |
| ext/raytrace | 0.83 | 1 | 10 | 26 | 13 | 3 | . | . | 2 | 1 | 6 | 2 | 6 | 3 | . | 14 | 1 | 2 | 8 |
| ext/rbtree | 0.16 | . | 4 | 54 | 14 | 2 | . | . | . | . | 5 | . | 3 | . | . | . | . | . | 17 |
| ext/template | 0.49 | . | 2 | 7 | 3 | 1 | . | . | 1 | . | 15 | 1 | 4 | 9 | 11 | 19 | 1 | 16 | 9 |
| ext/towers | 0.62 | . | 26 | 66 | 5 | 2 | . | . | . | . | . | . | . | . | . | . | . | . | 1 |
| ext/wordfreq | 0.12 | 2 | 4 | 14 | 10 | 2 | . | . | 2 | . | 3 | 1 | 3 | 9 | 15 | 24 | 2 | 5 | 3 |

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

| suite | n | interp | t1.call | t1.table | t1.arith | t1.move | t2 | jit.other | helpers | compiler | gc | alloc | table | string | strlib | ccall | libs | libc | other |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| core | 12 | 0.1 | 12.7 | 19.8 | 18.0 | 9.0 | 17.9 | 0.4 | 0.5 | 0.1 | 2.8 | 1.1 | 2.0 | 1.4 | 4.0 | 4.4 | 0.3 | 1.9 | 3.4 |
| ext | 20 | 2.3 | 8.8 | 24.4 | 11.1 | 5.2 | 2.7 | 0.2 | 1.8 | 0.2 | 5.7 | 1.1 | 7.2 | 4.0 | 2.6 | 11.8 | 1.5 | 2.8 | 6.6 |

### Opportunity ranking

Score of a category = sum over benchmarks of (its share of the benchmark's cycles) x (behind LJ). Categories that cost time in many programs that are behind LuaJIT rank first. 'programs' = benchmarks behind LuaJIT where the category has >= 5% of the cycles.

| rank | category | score | programs | top contributors |
|---:|:---|---:|---:|:---|
| 1 | t1.table | 3.09 | 27 | ext/bounce 0.43, ext/towers 0.41, core/richards 0.32 |
| 2 | t1.arith | 2.29 | 21 | core/spectralnorm 0.56, core/nbody 0.42, ext/bounce 0.26 |
| 3 | t1.call | 1.62 | 17 | core/fib 0.26, core/spectralnorm 0.19, ext/bigint 0.18 |
| 4 | ccall | 1.25 | 14 | ext/coroutines 0.16, ext/lcs 0.16, ext/funcs 0.15 |
| 5 | t2 | 0.96 | 4 | ext/matmul 0.33, core/sieve 0.30, core/mandelbrot 0.18 |
| 6 | t1.move | 0.76 | 11 | core/fib 0.28, core/spectralnorm 0.07, ext/bounce 0.04 |
| 7 | table | 0.69 | 13 | ext/deltablue 0.11, ext/havlak 0.10, ext/funcs 0.10 |
| 8 | other | 0.63 | 13 | ext/funcs 0.09, ext/raytrace 0.07, ext/minivm 0.06 |
| 9 | gc | 0.46 | 10 | ext/template 0.08, ext/havlak 0.06, ext/listrec 0.06 |
| 10 | string | 0.33 | 7 | ext/lzw 0.06, ext/base64 0.05, core/strings 0.05 |
| 11 | strlib | 0.31 | 5 | core/strings 0.13, ext/csv 0.07, ext/template 0.05 |
| 12 | libc | 0.29 | 4 | ext/template 0.08, ext/csv 0.04, ext/coroutines 0.02 |
| 13 | interp | 0.25 | 1 | ext/minivm 0.21, ext/coroutines 0.01, ext/raytrace 0.01 |
| 14 | helpers | 0.18 | 1 | ext/coroutines 0.03, ext/deltablue 0.02, ext/funcs 0.02 |
| 15 | libs | 0.16 | 1 | ext/coroutines 0.07, ext/lcs 0.02, ext/funcs 0.01 |
| 16 | alloc | 0.11 | 1 | ext/funcs 0.03, ext/raytrace 0.02, ext/havlak 0.01 |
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
| ext/wordfreq | GETUPVAL 15.0, GETTABLE 6.5, ADDI 5.4, RETURN1 5.1, CALL 5.0 | candidates 0, compiled 0, rejected 0, entries 0 | - |
