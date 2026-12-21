## Cycle attribution (qlua-jit, % of user-mode cycles)

| bench | behind LJ | interp | t1.call | t1.table | t1.arith | t1.move | t1.other | t2 | rec | helpers | compiler | gc | alloc | table | string | strlib | ccall | libs | libc | other |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| core/binarytrees | 0.00 | . | 11 | 18 | 4 | 14 | . | . | . | . | . | 24 | 13 | 16 | . | . | . | . | . | . |
| core/closures | 0.00 | . | 32 | 14 | 20 | 10 | . | . | . | 3 | . | 5 | 4 | . | . | . | 3 | 1 | 1 | 3 |
| core/fannkuch | 0.28 | . | . | 27 | 18 | 4 | . | 49 | . | . | . | . | . | . | . | . | . | . | . | 1 |
| core/fib | 0.51 | . | . | . | . | . | . | . | 99 | . | . | . | . | . | . | . | . | . | . | 1 |
| core/heapsort | 0.09 | . | 5 | 20 | 7 | 5 | . | 59 | . | . | . | 1 | . | 1 | . | . | . | . | 1 | . |
| core/json | 0.00 | . | 8 | 11 | 3 | 7 | . | . | . | 3 | . | 4 | 2 | 8 | 7 | 21 | 9 | 5 | 9 | 3 |
| core/mandelbrot | 0.21 | . | . | . | 4 | 1 | . | 93 | . | . | . | . | . | . | . | . | . | . | . | 1 |
| core/nbody | 0.54 | . | 1 | . | 1 | 1 | . | 95 | . | . | . | . | . | . | . | . | . | . | . | 1 |
| core/richards | 0.50 | . | 28 | 61 | 4 | 1 | . | 3 | . | 1 | . | . | . | . | . | . | . | . | . | 1 |
| core/sieve | 0.20 | . | . | . | . | . | . | 93 | . | . | . | . | . | 1 | . | . | . | . | 6 | . |
| core/spectralnorm | 0.58 | . | . | . | . | . | . | 96 | . | . | . | . | . | . | . | . | . | . | 1 | 1 |
| core/strings | 0.00 | 1 | 7 | 20 | 8 | 2 | . | . | . | 1 | . | 2 | 1 | 1 | 11 | 27 | 4 | 5 | 6 | 4 |
| ext/base64 | 0.00 | . | 11 | 5 | 15 | 5 | . | . | . | 7 | . | 17 | 3 | 12 | 10 | 1 | 4 | 4 | 1 | 4 |
| ext/bigint | 0.46 | . | 38 | 12 | 33 | 9 | . | . | . | . | . | 2 | 1 | 2 | . | . | . | . | 1 | 1 |
| ext/bounce | 0.82 | . | 11 | 55 | 27 | 6 | . | . | . | . | . | . | . | . | . | . | . | . | . | 1 |
| ext/coroutines | 0.48 | 2 | 6 | 10 | 12 | 4 | . | 1 | . | 6 | 0 | . | . | 6 | . | . | 27 | 18 | 5 | 3 |
| ext/csv | 0.16 | . | 2 | 7 | 3 | 1 | . | . | . | 5 | . | 6 | 2 | 13 | 9 | 22 | 7 | 3 | 8 | 12 |
| ext/deltablue | 0.59 | . | 10 | 29 | 3 | 1 | . | . | . | 4 | . | 6 | 2 | 17 | 1 | . | 17 | 2 | 1 | 6 |
| ext/eventsim | 0.13 | . | 15 | 39 | 11 | 6 | . | . | . | 2 | . | 11 | 2 | 11 | . | . | . | 2 | . | 1 |
| ext/funcs | 0.63 | 1 | 11 | 9 | 4 | 6 | . | . | . | 6 | . | 3 | 10 | 25 | 1 | 1 | 16 | 5 | 1 | 2 |
| ext/havlak | 0.35 | . | 2 | 15 | 2 | 1 | . | . | . | 5 | . | 24 | 5 | 28 | . | . | 11 | 1 | 1 | 4 |
| ext/lcs | 0.61 | . | 3 | 10 | 7 | 3 | . | . | . | 11 | . | 2 | 2 | 23 | . | 3 | 7 | 6 | 1 | 23 |
| ext/listrec | 0.30 | . | 14 | 34 | 7 | 8 | . | . | . | 3 | . | 14 | 2 | 10 | . | . | 4 | . | . | 2 |
| ext/lzw | 0.01 | . | 2 | 16 | 4 | 1 | 1 | . | . | 4 | . | 10 | 1 | 12 | 24 | 2 | 3 | 2 | 3 | 13 |
| ext/matmul | 0.52 | . | . | 2 | 1 | . | . | 92 | . | . | 1 | . | 1 | 1 | . | . | . | . | . | 1 |
| ext/minivm | 0.59 | 43 | 10 | 19 | 2 | 1 | . | . | . | 2 | . | . | 1 | 12 | . | . | . | . | . | 10 |
| ext/queens | 0.04 | . | 2 | 36 | 24 | 37 | . | . | . | . | . | . | . | . | . | . | . | . | . | . |
| ext/raytrace | 0.83 | 2 | 10 | 23 | 12 | 2 | . | . | . | 6 | 1 | 6 | 3 | 16 | 1 | . | 9 | 1 | 2 | 6 |
| ext/rbtree | 0.05 | . | 5 | 51 | 14 | 2 | . | . | . | 1 | . | 4 | 1 | 4 | . | . | . | . | . | 17 |
| ext/template | 0.45 | . | 2 | 8 | 3 | 1 | . | . | . | 3 | . | 15 | 8 | 6 | 7 | 14 | 13 | 1 | 13 | 6 |
| ext/towers | 0.62 | . | 28 | 64 | 4 | 2 | . | . | . | . | . | . | . | . | . | . | . | . | . | 1 |
| ext/wordfreq | 0.00 | 2 | 5 | 17 | 12 | 3 | . | . | . | 3 | 1 | 3 | 1 | 5 | 10 | 11 | 12 | 5 | 4 | 5 |

Columns (categories under 0.5% everywhere are left out; '.' = under 0.5%):

- `interp`: interpreter loop (luaV_execute: code never compiled, and exits)
- `t1.call`: tier-1 code: calls/returns (CALL, RETURN*, TAILCALL, VARARG*)
- `t1.table`: tier-1 code: table access (GET*/SET*, SELF, NEWTABLE, SETLIST, LEN)
- `t1.arith`: tier-1 code: arithmetic, compare, tests, jumps and loops
- `t1.move`: tier-1 code: moves, loads, upvalues
- `t1.other`: tier-1 code: other (CLOSURE, CONCAT, CLOSE, probes, ...)
- `t2`: tier-2 region code
- `rec`: recursion-tier code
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

| suite | n | interp | t1.call | t1.table | t1.arith | t1.move | t1.other | t2 | rec | helpers | compiler | gc | alloc | table | string | strlib | ccall | libs | libc | other |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| core | 12 | 0.1 | 7.7 | 14.3 | 5.8 | 3.7 | 0.0 | 40.7 | 8.2 | 0.7 | 0.2 | 3.0 | 1.8 | 2.4 | 1.6 | 4.0 | 1.4 | 0.9 | 2.0 | 1.4 |
| ext | 20 | 2.5 | 9.4 | 23.0 | 10.1 | 5.1 | 0.1 | 4.7 | 0.0 | 3.4 | 0.2 | 6.2 | 2.2 | 10.2 | 3.2 | 2.7 | 6.5 | 2.5 | 2.1 | 5.9 |

### Opportunity ranking

Score of a category = sum over benchmarks of (its share of the benchmark's cycles) x (behind LJ). Categories that cost time in many programs that are behind LuaJIT rank first. 'programs' = benchmarks behind LuaJIT where the category has >= 5% of the cycles.

| rank | category | score | programs | top contributors |
|---:|:---|---:|---:|:---|
| 1 | t1.table | 2.24 | 20 | ext/bounce 0.45, ext/towers 0.39, core/richards 0.31 |
| 2 | t2 | 2.14 | 7 | core/spectralnorm 0.55, core/nbody 0.51, ext/matmul 0.48 |
| 3 | t1.call | 0.99 | 12 | ext/bigint 0.17, ext/towers 0.17, core/richards 0.14 |
| 4 | table | 0.84 | 12 | ext/funcs 0.16, ext/lcs 0.14, ext/raytrace 0.13 |
| 5 | t1.arith | 0.84 | 11 | ext/bounce 0.22, ext/bigint 0.15, ext/raytrace 0.10 |
| 6 | ccall | 0.57 | 8 | ext/coroutines 0.13, ext/deltablue 0.10, ext/funcs 0.10 |
| 7 | rec | 0.50 | 1 | core/fib 0.50 |
| 8 | other | 0.43 | 8 | ext/lcs 0.14, ext/minivm 0.06, ext/raytrace 0.05 |
| 9 | gc | 0.36 | 8 | ext/havlak 0.08, ext/template 0.07, ext/raytrace 0.05 |
| 10 | t1.move | 0.30 | 7 | ext/bounce 0.05, ext/bigint 0.04, ext/funcs 0.04 |
| 11 | interp | 0.28 | 1 | ext/minivm 0.25, ext/raytrace 0.01, ext/coroutines 0.01 |
| 12 | helpers | 0.27 | 5 | ext/lcs 0.06, ext/raytrace 0.05, ext/funcs 0.03 |
| 13 | libs | 0.19 | 2 | ext/coroutines 0.09, ext/lcs 0.03, ext/funcs 0.03 |
| 14 | alloc | 0.19 | 2 | ext/funcs 0.06, ext/template 0.04, ext/raytrace 0.02 |
| 15 | libc | 0.16 | 3 | ext/template 0.06, ext/coroutines 0.02, ext/raytrace 0.02 |
| 16 | strlib | 0.12 | 2 | ext/template 0.06, ext/csv 0.04, ext/lcs 0.02 |
| 17 | string | 0.07 | 3 | ext/template 0.03, ext/csv 0.01, ext/raytrace 0.01 |
| 18 | compiler | 0.03 | 0 |  |
| 19 | jit.other | 0.01 | 0 |  |

### Tier-1 hot opcodes and tier-2 regions (LUA_JIT_STATS=1 run)

| bench | top 5 opcodes by tier-1 executions (M) | tier 2 | rejected loops (reason: lines) |
|:---|:---|:---|:---|
| core/binarytrees | MOVE 16.1, RETURN1 12.9, CALL 12.9, GETUPVAL 12.8, GETI 9.6 | candidates 0, compiled 0, rejected 0, entries 0 | - |
| core/closures | MOVE 22.7, GETUPVAL 21.0, CALL 14.9, FORLOOP 12.9, RETURN1 12.6 | candidates 10, compiled 6, rejected 10, entries 390 | call not inlined: 74,29,36,52,91,101,107,118; call-out overhead: 98; callee not compiled: 44 |
| core/fannkuch | ADDI 18.3, JMP 12.4, SETTABLE 12.2, GETTABLE 12.0, LOADI 11.5 | candidates 5, compiled 5, rejected 0, entries 7186041 | - |
| core/fib | RETURN1 0.0, ADD 0.0, CALL 0.0, GETUPVAL 0.0, ADDI 0.0 | candidates 0, compiled 0, rejected 0, entries 0; rec 1 fn, 32 entries | - |
| core/heapsort | GETFIELD 8.3, GETTABLE 8.0, MOVE 7.5, GETUPVAL 5.8, LT 5.2 | candidates 8, compiled 1, rejected 7, entries 626790 | call not inlined: 94,34,37,82,52,53,72 |
| core/json | MOVE 13.8, CALL 7.7, GETUPVAL 7.2, ADDI 6.6, EQI 4.2 | candidates 5, compiled 0, rejected 5, entries 0 | call not inlined: 210,55,45,236,246 |
| core/mandelbrot | MUL 1.9, LOADF 1.8, ADD 1.8, ADDI 0.6, LOADI 0.5 | candidates 1, compiled 1, rejected 0, entries 462383 | - |
| core/nbody | MOVE 1.4, LOADI 0.7, RETURN0 0.3, FORPREP 0.3, CALL 0.3 | candidates 3, compiled 1, rejected 1, entries 349995 | call not inlined: 120 |
| core/richards | GETFIELD 27.9, SETFIELD 10.9, TEST 9.7, SELF 9.7, CALL 6.9 | candidates 5, compiled 3, rejected 8, entries 146436 | call not inlined: 232; non-numeric operand: 49 |
| core/sieve | FORLOOP 0.1, SETTABLE 0.1, LOADI 0.0, MOVE 0.0, FORPREP 0.0 | candidates 6, compiled 10, rejected 1, entries 829 | call not inlined: 40 |
| core/spectralnorm | ADD 0.1, MOVE 0.1, LOADI 0.1, MUL 0.1, ADDI 0.1 | candidates 7, compiled 5, rejected 4, entries 29041 | call not inlined: 42; callee not compiled: 14; spilled loop or inlined value: 12,22 |
| core/strings | MOVE 9.1, ADDI 7.9, CALL 6.2, GETTABUP 5.8, GETFIELD 5.8 | candidates 6, compiled 3, rejected 5, entries 192 | call not inlined: 24,64,78,90,98 |
| ext/base64 | GETUPVAL 17.5, CALL 7.7, MODK 7.7, MULK 5.6, GETTABLE 5.6 | candidates 6, compiled 0, rejected 5, entries 0 | call not inlined: 83,24,101,92,91 |
| ext/bigint | GETUPVAL 44.3, ADD 25.3, GETTABLE 25.3, MUL 23.7, FORLOOP 15.2 | candidates 11, compiled 10, rejected 9, entries 662 | call not inlined: 42,46,103,92,122,63,68,83; call-out overhead: 76 |
| ext/bounce | GETFIELD 50.5, GETUPVAL 33.6, SETFIELD 21.2, MUL 21.0, ADD 21.0 | candidates 4, compiled 0, rejected 4, entries 0 | call not inlined: 63,72,71,79 |
| ext/coroutines | GETFIELD 13.3, GETUPVAL 11.2, CALL 7.2, MOVE 5.1, SETFIELD 4.0 | candidates 7, compiled 3, rejected 4, entries 31383 | call not inlined: 18,169,158,195 |
| ext/csv | MOVE 6.5, CALL 5.8, ADDI 3.9, SELF 3.8, GETUPVAL 3.0 | candidates 2, compiled 0, rejected 2, entries 0 | call not inlined: 57,89 |
| ext/deltablue | GETFIELD 20.2, CALL 7.2, SELF 5.8, GETUPVAL 5.3, EQ 5.2 | candidates 11, compiled 0, rejected 10, entries 0 | call not inlined: 512,410,390,525,554,539,23,566,571,579 |
| ext/eventsim | GETFIELD 29.3, GETTABLE 10.7, LT 10.7, CALL 9.0, GETUPVAL 7.5 | candidates 5, compiled 0, rejected 5, entries 0 | call not inlined: 34,209,59,192,139 |
| ext/funcs | GETUPVAL 11.7, CALL 7.3, MOVE 5.9, VARARG 4.2, LOADI 3.1 | candidates 5, compiled 8, rejected 8, entries 2814 | call not inlined: 60,67; callee not compiled: 73; non-numeric constant: 30; non-numeric operand: 30 |
| ext/havlak | GETFIELD 5.0, GETTABLE 3.7, MOVE 3.4, SETTABLE 3.3, GETUPVAL 3.2 | candidates 7, compiled 1, rejected 13, entries 64 | call not inlined: 365,362,358; non-numeric operand: 155 |
| ext/lcs | ADDI 20.2, GETTABLE 18.2, MOVE 12.9, CALL 11.6, FORLOOP 11.6 | candidates 10, compiled 15, rejected 7, entries 1001 | call not inlined: 71,97,94,22,31,138,126 |
| ext/listrec | GETFIELD 37.4, EQK 37.0, JMP 16.9, MOVE 15.3, GETUPVAL 8.1 | candidates 2, compiled 7, rejected 1, entries 889 | call not inlined: 62 |
| ext/lzw | MOVE 16.5, GETUPVAL 6.0, GETTABLE 5.5, CALL 4.9, FORLOOP 4.3 | candidates 8, compiled 1, rejected 6, entries 100 | call not inlined: 36,71,23,46,79,119 |
| ext/matmul | GETTABLE 0.7, FORLOOP 0.5, SETTABLE 0.5, MOVE 0.4, LOADI 0.4 | candidates 11, compiled 33, rejected 1, entries 202905 | callee not compiled: 13 |
| ext/minivm | GETFIELD 27.0, GETTABLE 11.0, ADDI 10.2, CALL 9.8, MOVE 7.6 | candidates 5, compiled 7, rejected 2, entries 398; rec 1 fn, 13 entries | call not inlined: 65,247 |
| ext/queens | GETUPVAL 63.1, ADD 35.3, GETTABLE 26.7, TEST 26.7, FORLOOP 17.6 | candidates 4, compiled 6, rejected 1, entries 658 | call not inlined: 30 |
| ext/raytrace | GETFIELD 22.1, MUL 8.6, MOVE 6.2, SUB 5.3, CALL 4.9 | candidates 3, compiled 0, rejected 3, entries 0 | call not inlined: 158,104,157 |
| ext/rbtree | GETFIELD 36.6, LT 19.0, EQ 14.7, JMP 11.6, MOVE 6.3 | candidates 8, compiled 0, rejected 47, entries 0 | call not inlined: 293,302,310,156; non-numeric operand: 78,100,20,149 |
| ext/template | CALL 4.3, MOVE 4.1, GETTABLE 2.6, EQK 2.6, LEN 1.9 | candidates 1, compiled 0, rejected 1, entries 0 | call not inlined: 162 |
| ext/towers | GETFIELD 24.3, MOVE 18.3, CALL 12.2, SELF 12.2, SETFIELD 9.1 | candidates 3, compiled 1, rejected 2, entries 116 | call not inlined: 70,69 |
| ext/wordfreq | GETUPVAL 15.0, GETTABLE 6.5, ADDI 5.4, RETURN1 5.1, CALL 5.0 | candidates 5, compiled 0, rejected 5, entries 0 | call not inlined: 23,34,43,98,103 |
