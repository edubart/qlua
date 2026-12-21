# Tier-2 census of abandonment (2026-12-21)

A measurement, not an optimization. Tree: branch `jit-abandon` (from `jit` at e801553a, with t2spill, t2grow, t2bi). Suites: core (`bench/*.lua`, 12) and ext (`bench/held/*.lua`, 20); the validation suite was not run. Made by `bench/census.sh` (~60 s), which now also writes `abandon.md` with `bench/census/abandon.lua`. No JIT file changed: the new data come from the instrumented scratch interpreter (`bench/census/pcc.h`, `pcc_loop`):

- per loop (one record per back-edge pc; back-edges sharing a head are merged into one loop), per **iteration** (one execution of the back-edge pc; the test before a closing JMP and the TFORCALL before a TFORLOOP stand in for them, as the interpreter runs those without a fetch) the set of **blocking pcs** that ran since the head. Blocking = outside tier 2's static whitelist (`supported()` + CLOSE + a one-argument one-result CALL, as `precheck()` / `callshape()`; a backward JMP = inner loop). Iterations interleaved with a recursive activation of the same function count as dirty.
- per loop **instance**, at its first back-edge (where tier 1 enters a region, and where a region is compiled), the int/float tags of every frame slot.
- the JIT side is the existing `LUA_JIT_LOOPS` file (state, rejection reason and pc, deopts by reason and guard pc, tier-1 per-pc counts).

## Findings

1. **Blockers in non-candidate loops are almost never cold.** Of the bytecodes in non-candidate loops (mean 48% of a program), the share that would become eligible if each blocking instruction were a region EXIT instead of a reason to refuse the loop is, counting only clean iterations (no blocker ran): **1.18% of the suite's bytecodes on average at a 1% or 5% threshold, 3.81% at 25%**, and it comes from three loops: minivm.lua:87 (36.5%; blockers on 0.92% of iterations, but the loop is closed by a test and its function is never compiled, so exits alone do not open it), queens.lua:30 (94%; the recursive call and the boolean stores of the 'safe' branch run on 10.6% of iterations, eligible only at 25%), wordfreq.lua:98 (1.8%; an error call never taken). Per blocking class, the share of iterations of loops containing it on which the class does NOT run: return 99.5%, cold calls 99.1%, booleans 85%, inner loops 70%, alloc 62%, global 51%, upvalue writes 51%, but the loops that contain those also contain a hot blocker: field get/set (free on 13.5% of iterations), SELF 9%, string calls 11%, `#` 21%, math calls 25% (the shapes t2bi does not take: lcs.lua:98 `math.min` with 3 arguments, base64.lua:55 `math.floor` as the last argument of another call, C=0), Lua calls 35%, generic-for 0%. Exits at cold blockers are not where the uncovered bytecodes are; the hot blockers (field, SELF, calls, `#`) have to be lowered.
2. **Rejections: 11 candidates, 4 reasons**. `non-numeric operand` matmul.lua:43 22.6% (MUL on `b[k][j]`: the row load is a table), `callee load` / `callee` closures 27.4% (closures.lua:52, :29, :101: the callee is a closure in a register/upvalue that varies), funcs.lua:60 3.4%, json.lua:236 0.5%, sieve.lua:40 ~0; `conflict` only matmul.lua:26 (`row[i] = a[i][j]` in transpose, 0.4%, at the merge into the head from FORLOOP pc 18; the JIT records the pc only, not the slot); strings.lua:44 / funcs.lua:30 / matmul.lua:75 non-numeric operand ~0. Total rejected: 37.3% of closures, 22.9% of matmul, 3.4% of funcs, <1% elsewhere. Type conflicts at merges (int vs float, typed vs untyped on one path) are **not** a measurable source of abandonment in this suite (one loop, 0.4% of one program).
3. **Give-ups and deopts**: 2 regions given up (lcs.lua:92 at GETI L92, minivm.lua:348 at SETTABLE L348; 64 table deopts in 64 entries each; 0.03% / 0.01% of their programs run in tier 1 afterwards) plus sieve.lua:33 (never entered). Frequent deopts are all growth stores now excused by t2grow: bigint.lua:42 0.91 deopts per entry (48K), bigint.lua:25 0.88, lcs.lua:53 0.91, sieve.lua:9 0.91, queens.lua:13/14 0.81, richards.lua:40 0.67: one per table resize/append-at-end, each costing a tier-1 continuation of 2-7 bytecodes; no arith or type deopts anywhere; one entry-guard miss in the whole suite (heapsort). Tier-1 continuations after deopts total <= 0.2% of any program.
4. **Entry types**: 31 candidate loops (1.1G own bytecodes) have entry-type records; **none** sees a second int/float signature on the slots it reads across its instances, and the JIT's entry-guard miss counter is 1 over the suite. A second compiled version per region would serve nothing here; compiling at the first back-edge is representative for every candidate loop of the suite.
5. **Re-entry**: after a mid-iteration exit tier 1 runs 2-7 body bytecodes before re-entering (bigint.lua:42 7.0, bigint.lua:25 3.5, lcs/sieve/queens 2-3), i.e. less than one iteration; the two given-up regions are the exceptions (lcs.lua:92 515, minivm.lua:348 280 bytecodes per deopt, all of what tier 1 then runs). Summed, re-entry bytecodes are <= 0.2% of any program.

**Reading for the owner's direction** ("minimize code that abandons a loop or an inline"): in this suite abandonment by *rarity* is small. The dynamic forms (rejection on types, give-up, entry-type misses, re-entry) together cost under 1% of any program except the rejected loops of closures (callee varies) and matmul (a table-valued array element used as an operand). The large shares are loops refused for blockers that run on most iterations. The two structural items with a measurable share are minivm's test-closed dispatch loop in a function compiled never (36.5%: OSR plus `repeat`-shaped loops) and queens' loop whose recursive call/boolean stores run on 10.6% of iterations (94%, eligible only if a 10%-frequent exit is acceptable and the recursion itself stays in tier 1).

## Limits

- Shares are of executed bytecodes (instrumented interpreter), not cycles. 'clean' scales a loop's own bytecodes by its clean-iteration fraction; per-iteration lengths are not recorded.
- The JMP after a test and TFORLOOP are not counted by the existing per-pc counter (the interpreter runs them without a fetch): loops' own bytecodes miss those, iterations do not.
- Entry types are taken at the first back-edge of each instance; re-entries after deopts in the middle of an instance are not separately typed (they would only matter if types changed within an instance).
- The 'conflict' slot and types of matmul.lua:26 are not recorded: the JIT reports only the pc, and `ljit_r_t2.c` was not to be edited.

## 1. Cold-path blockers in loops that are not candidates

Loops with no tier-2 candidate record, bytecodes attributed to the innermost loop ('own'). A loop's iteration = one execution of its back-edge pc; a blocker = a pc outside tier 2's static whitelist (`pcc_t2ok`: `supported()` + CLOSE + one-argument one-result CALL; a backward JMP = inner loop). Iterations a recursive call of the same function interleaves with are counted as dirty. Loops closed by a test (`repeat`, or a `while` whose back jump follows a test), in a function tier 1 never compiled, or over 512 bytecodes are never selected whatever their body: they are counted (third column) and included in the eligibility columns. Eligible at t = every blocker of the loop runs on under t of its iterations; 'clean' = own bytecodes x fraction of iterations on which no blocker ran (what a region with exits at the blockers would run); 'upper' = all own bytecodes of those loops.

| program | not-cand. % | of which closed by a test / never compiled / too long | clean iterations, all nc loops | eligible <1%: clean / upper | <5% | <25% |
|:--|--:|--:|--:|:--|:--|:--|
| binarytrees | 0.3 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| closures | 29.4 | 0.0 | 2.9 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| fannkuch | 29.8 | 9.6 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| fib | 0.0 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| heapsort | 15.8 | 1.5 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| json | 54.0 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| mandelbrot | 1.9 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| nbody | 99.0 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| richards | 24.4 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| sieve | 0.1 | 0.0 | 0.1 | 0.0 / 0.0 | 0.0 / 0.0 | 0.1 / 0.1 |
| spectralnorm | 47.1 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| strings | 89.9 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| base64 | 99.9 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| bigint | 0.1 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| bounce | 10.5 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| coroutines | 61.0 | 0.5 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| csv | 84.7 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| deltablue | 27.8 | 2.2 | 0.2 | 0.0 / 0.0 | 0.2 / 0.2 | 0.2 / 0.2 |
| eventsim | 44.3 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| funcs | 38.1 | 0.0 | 2.4 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| havlak | 66.0 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| lcs | 93.4 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| listrec | 63.9 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| lzw | 88.2 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| matmul | 1.2 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| minivm | 57.6 | 36.5 | 35.9 | 35.9 / 36.5 | 35.9 / 36.5 | 35.9 / 36.6 |
| queens | 94.0 | 0.0 | 84.1 | 0.0 / 0.0 | 0.0 / 0.0 | 84.1 / 94.0 |
| raytrace | 11.8 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| rbtree | 70.0 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| template | 84.5 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| towers | 0.0 | 0.0 | 0.0 | 0.0 / 0.0 | 0.0 / 0.0 | 0.0 / 0.0 |
| wordfreq | 49.2 | 0.0 | 1.8 | 1.8 / 1.8 | 1.8 / 1.8 | 1.8 / 1.8 |
| mean | | | | 1.18 | 1.18 | 3.81 |
| programs >= 1% | | | | 2 | 2 | 3 |

### Per blocking class: share of iterations on which no blocker of the class runs

Over not-candidate loops containing the class (weighted by the loops' own bytecodes); 'free' = own bytecodes x fraction of iterations free of the class.

| class | own bytecodes in loops with it (M) | iterations free of it % | programs (own% of program in such loops) |
|:--|--:|--:|:--|
| call:lua | 731.6 | 35.2 | queens 94, lzw 72, havlak 60, spectralnorm 47, template 45, eventsim 44, coroutines 38, json 25, deltablue 25, minivm 21, funcs 21, closures 19, heapsort 16, raytrace 12, rbtree 11, csv 3, listrec 2, nbody 1 |
| field | 687.6 | 13.5 | nbody 98, strings 77, csv 76, rbtree 65, listrec 64, havlak 58, minivm 57, template 49, wordfreq 37, coroutines 30, richards 24, funcs 16, eventsim 11, deltablue 9, raytrace 4, heapsort 3 |
| bool | 421.1 | 85.2 | queens 94, listrec 60, csv 52, lcs 35, rbtree 24, fannkuch 13, havlak 12, deltablue 4 |
| inner | 414.0 | 69.5 | rbtree 64, csv 52, template 41, eventsim 38, minivm 36, coroutines 31, fannkuch 30, json 27, nbody 24, richards 23, havlak 12, deltablue 2, heapsort 2, mandelbrot 2 |
| call:string | 374.2 | 10.6 | lcs 93, csv 81, strings 77, lzw 72, base64 70, template 64, json 43, wordfreq 37 |
| self | 370.0 | 9.3 | lcs 93, lzw 72, csv 62, wordfreq 46, havlak 35, coroutines 30, deltablue 26, template 23, richards 23, raytrace 12, rbtree 11, bounce 11, eventsim 6 |
| global | 320.6 | 50.6 | csv 81, strings 77, template 68, minivm 57, json 43, wordfreq 39, havlak 30, lzw 17, deltablue 10, eventsim 9, closures 5, heapsort 2, funcs 2 |
| return | 301.7 | 99.5 | listrec 60, rbtree 59, csv 47, json 43, minivm 36, havlak 19, template 15, fannkuch 10, deltablue 4 |
| len | 283.6 | 21.0 | lzw 87, csv 75, base64 70, json 54, template 50, havlak 48, wordfreq 38, deltablue 12, strings 10, funcs 9, closures 6, coroutines 5 |
| alloc | 280.0 | 61.9 | csv 76, lzw 72, minivm 57, template 49, wordfreq 37, base64 36, havlak 17, strings 10, coroutines 5, heapsort 3, deltablue 1 |
| call:cold | 174.2 | 99.1 | minivm 57, csv 52, json 43, lzw 16, deltablue 5, eventsim 4, heapsort 2, wordfreq 2 |
| call:C | 95.0 | 31.1 | coroutines 61, havlak 24, funcs 22, csv 19, deltablue 8, closures 5 |
| call:math | 94.3 | 25.2 | lcs 58, base64 34, havlak 1 |
| gfor | 78.9 | 0.0 | havlak 59, template 27, coroutines 26, wordfreq 10, funcs 8, deltablue 5, strings 3, json 2 |
| misc | 44.7 | 49.8 | template 27, lzw 16, json 16, funcs 6, closures 5, csv 3 |
| upvalw | 44.2 | 51.3 | coroutines 30, base64 30 |
| untracked | 1.9 | 80.9 | rbtree 2 |

### Hottest not-candidate loops whose every blocker runs on under 25% of iterations

blockers: op, line, class, share of iterations on which it ran (5 most frequent).

| program | loop | own % | iterations | clean iterations % | max blocker rate % | also structural | blockers |
|:--|:--|--:|--:|--:|--:|:--|:--|
| queens | queens.lua:30 | 94.0 | 17640240 | 89.4 | 10.60 | - | LOADTRUE L32 [bool] 10.60%; LOADFALSE L35 [bool] 10.60%; LOADFALSE L35 [bool] 10.60%; CALL L34 [call:lua] 10.60%; LOADTRUE L32 [bool] 10.60% |
| minivm | minivm.lua:87 | 36.5 | 3002751 | 98.2 | 0.92 | closed by a test, function never compiled | NEWTABLE L138 [alloc] 0.92%; FORLOOP L140 [inner] 0.92%; GETFIELD L149 (GETFIELD) [field] 0.92%; FORPREP L140 [inner] 0.92%; GETFIELD L150 (GETFIELD) [field] 0.92%; +13 more |
| wordfreq | wordfreq.lua:98 | 1.8 | 188409 | 100.0 | 0.00 | - | CALL L99 [call:cold] 0.00%; GETTABUP L99 (GETTABUP) [global] 0.00% |

## 2. Rejected candidates

why/pc: the JIT's reason and the pc being lowered (LUA_JIT_LOOPS). body% includes inner loops; t1 body%: bytecodes of the body run by tier 1.

| program | loop | reason | pc | own % | body % | t1 body % |
|:--|:--|:--|:--|--:|--:|--:|
| matmul | matmul.lua:43 | non-numeric operand | pc 25 MUL L43 | 22.6 | 22.6 | 22.6 |
| closures | closures.lua:52 | callee load | pc 7 CALL L52 | 14.1 | 14.1 | 14.1 |
| closures | closures.lua:29 | callee | pc 8 CALL L29 | 7.8 | 7.8 | 7.8 |
| closures | closures.lua:101 | callee load | pc 104 CALL L101 | 5.5 | 5.5 | 5.5 |
| funcs | funcs.lua:60 | callee | pc 8 CALL L60 | 3.4 | 3.4 | 3.4 |
| json | json.lua:236 | callee | pc 68 CALL L236 | 0.5 | 0.5 | 0.5 |
| matmul | matmul.lua:26 | conflict | pc 18 FORLOOP L25 | 0.4 | 0.4 | 0.4 |
| strings | strings.lua:44 | non-numeric operand | pc 26 GETTABLE L44 | 0.1 | 0.1 | 0.1 |
| funcs | funcs.lua:30 | non-numeric operand | pc 10 EQK L30 | 0.0 | 0.0 | 0.0 |
| matmul | matmul.lua:75 | non-numeric operand | pc 7 ADD L75 | 0.0 | 0.0 | 0.0 |
| sieve | sieve.lua:40 | callee | pc 33 CALL L40 | 0.0 | 0.0 | 0.0 |

## 3. Regions with guard failures (deopts) or given up

deopts by reason m(entry miss)/a(arith)/t(table)/y(type); per entry = all deopts / region entries; guards: first 4 failing guard pcs with counts; t1 body%: body bytecodes run by tier 1 (first iterations of every instance + continuations); t1/deopt: tier-1 body bytecodes beyond one first iteration per instance, per deopt.

| program | loop | state | entries | deopts | per entry | guards | t1 body % | t1 bc / deopt |
|:--|:--|:--|--:|:--|--:|:--|--:|--:|
| heapsort | heapsort.lua:18 | on | 626790 | m1/a0/t0/y0 | 0.0000 | entry-guard pc 3 MULK L18 x1 | 6.54 | 0.0 |
| bigint | bigint.lua:42 | on | 52869 | m0/a0/t48052/y0 | 0.9089 | table pc 15 SETTABLE L43 x48052 | 0.18 | 7.0 |
| sieve | sieve.lua:9 | on | 1373 | m0/a0/t1255/y0 | 0.9141 | table pc 6 SETTABLE L9 x1255 | 0.00 | 2.0 |
| fannkuch | fannkuch.lua:17 | on | 1088641 | m0/a0/t8/y0 | 0.0000 | table pc 22 SETTABLE L17 x8 | 1.56 | 0.1 |
| lcs | lcs.lua:53 | on | 121616 | m0/a0/t110560/y0 | 0.9091 | table pc 14 SETTABLE L53 x110560 | 0.20 | 2.0 |
| bigint | bigint.lua:25 | on | 56283 | m0/a0/t49561/y0 | 0.8806 | table pc 32 SETTABLE L30 x24872; table pc 29 SETTABLE L27 x24466; table pc 11 GETTABLE L25 x219; table pc 15 GETTABLE L25 x4 | 0.12 | 3.5 |
| havlak | havlak.lua:264 | on | 84 | m0/a0/t84/y0 | 1.0000 | table pc 152 SETTABLE L264 x84 | 0.37 | 0.0 |
| lcs | lcs.lua:92 | given up | 64 | m0/a0/t64/y0 | 1.0000 | table pc 17 GETI L92 x64 | 0.03 | 515.3 |
| bigint | bigint.lua:56 | on | 187 | m0/a0/t162/y0 | 0.8663 | table pc 9 SETTABLE L56 x162 | 0.00 | 1.8 |
| minivm | minivm.lua:348 | given up | 64 | m0/a0/t64/y0 | 1.0000 | table pc 19 SETTABLE L348 x64 | 0.01 | 279.9 |
| queens | queens.lua:14 | on | 1421 | m0/a0/t1145/y0 | 0.8058 | table pc 17 SETTABLE L14 x1145 | 0.00 | 3.0 |
| queens | queens.lua:13 | on | 1066 | m0/a0/t869/y0 | 0.8152 | table pc 10 SETTABLE L13 x869 | 0.00 | 2.0 |
| richards | richards.lua:40 | on | 432 | m0/a0/t288/y0 | 0.6667 | table pc 6 SETTABLE L40 x288 | 0.00 | 1.9 |
| spectralnorm | spectralnorm.lua:38 | on | 4 | m0/a0/t3/y0 | 0.7500 | table pc 25 SETTABLE L38 x3 | 0.00 | 2.0 |
| sieve | sieve.lua:33 | given up | 0 | m0/a0/t0/y0 | 0.0000 |  | 0.00 | 0.0 |
| fannkuch | fannkuch.lua:10 | on | 8 | m0/a0/t8/y0 | 1.0000 | table pc 13 SETTABLE L10 x8 | 0.00 | 2.6 |

## 4. Entry types of candidate loops

Types of the slots the region reads before writing (pc order), at the first back-edge of each instance of the loop (where tier 1 enters the region; i = int, f = float, - = other). The first instance's types are the compile-time types (marked *). miss = instances whose types differ on a slot that was int/float at compile time (the entry guard fails on every back-edge of such an instance); be = back-edges of those instances; first = most common? = is the compile-time signature the one with the most back-edges; JIT m = entry-guard deopts counted by the JIT. Only loops with more than one signature.

Candidate loops with entry-type records: 31 (1111M own bytecodes); with more than one signature on the slots they read: 0.

| program | loop | state | instances | signatures | miss inst. | miss be | first = most common | JIT m | signatures (slot+type, instances/back-edges) |
|:--|:--|:--|--:|--:|--:|--:|:--|--:|:--|

## 5. Re-entry after a mid-iteration exit

Deopts other than entry misses (each leaves the region inside an iteration; tier 1 runs to the back-edge, whose probe re-enters). t1 bc/deopt = tier-1 body bytecodes beyond one first iteration per instance, per deopt (an estimate of the bytecodes run before re-entry); iteration length = body bytecodes per head execution.

| program | loop | mid-iteration deopts | iteration length | t1 bc / deopt | those bytecodes % of program | loop own % |
|:--|:--|--:|--:|--:|--:|--:|
| bigint | bigint.lua:42 | 48052 | 12.0 | 7.0 | 0.2 | 27.19 |
| sieve | sieve.lua:9 | 1255 | 2.0 | 2.0 | 0.0 | 21.45 |
| fannkuch | fannkuch.lua:17 | 8 | 3.0 | 0.1 | 0.0 | 14.02 |
| lcs | lcs.lua:53 | 110560 | 2.0 | 2.0 | 0.2 | 6.41 |
| bigint | bigint.lua:25 | 49561 | 12.5 | 3.5 | 0.1 | 4.41 |
| havlak | havlak.lua:264 | 84 | 3.0 | 0.0 | 0.0 | 0.37 |
| lcs | lcs.lua:92 | 64 | 3.0 | 515.3 | 0.0 | 0.03 |
| bigint | bigint.lua:56 | 162 | 2.0 | 1.8 | 0.0 | 0.01 |
| minivm | minivm.lua:348 | 64 | 2.0 | 279.9 | 0.0 | 0.01 |
| queens | queens.lua:14 | 1145 | 3.0 | 3.0 | 0.0 | 0.01 |
| queens | queens.lua:13 | 869 | 2.0 | 2.0 | 0.0 | 0.00 |
| richards | richards.lua:40 | 288 | 2.0 | 1.9 | 0.0 | 0.00 |
| spectralnorm | spectralnorm.lua:38 | 3 | 2.0 | 2.0 | 0.0 | 0.00 |
| fannkuch | fannkuch.lua:10 | 8 | 3.0 | 2.6 | 0.0 | 0.00 |
