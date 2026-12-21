# Tier-2 loop and function census (2026-12-21)

A measurement, not an optimization. Tree: branch `jit-t2-census` (from `jit` at 65d08037). Suites: core (`bench/*.lua`, 12) and ext (`bench/held/*.lua`, 20). The validation suite was not run.

How it was made (`bench/census.sh`, about 30 s):

- **Weights** come from an instrumented copy of the plain interpreter (`bench/census/pcc.patch` + `pcc.h`, built with `JIT=0` in a scratch directory; no upstream file of the tree changes). It counts every executed bytecode per pc, and records per call site the callee (and whether the closure varies), per function the observed argument and result types, per field access the receiver (same table or not, key's hash node stable or not) and the value types, and per integer-key table access whether the key was inside the array part.
- **Tier-2 status** comes from the JIT itself: `LUA_JIT_LOOPS=<file>` (new, in `ljit.c` / `ljit_r_t2.c` / `ljit_t2.h` only) writes, per compiled function, the tier-1 per-pc execution counts (the existing `LUA_JIT_STATS` counters) and, per tier-2 candidate, its state, entries, deopts by reason, the rejection reason with the pc being lowered, the pc and reason of the guards that failed, and how many integer and float registers the region wants. With the variable unset nothing is written and no code changes; the only always-on change is that the `t2_deopt` stub's immediate carries the exit pc above the reason (`pc << 4 | reason`), decoded in the cold helper.
- `bench/census/census.lua` finds the loops in the bytecode (FORLOOP, TFORLOOP, backward JMP; a backward JMP right after a compare is `repeat`), nests them, applies tier 2's static pre-check (same opcode list as `supported()` in `ljit_r_t2.c`), attributes each executed bytecode to its innermost enclosing loop, and joins with the JIT's file by source:linedefined:lastlinedefined:sizecode. "Tier 2" bytecodes = executions of a compiled region's body pcs that tier 1 did not count (this also includes the handful of iterations run before compilation and iterations run inside regions later given up; see the interp column).

## Findings

1. **Tier 2 covers 9.4% of the executed bytecodes on average** (mean of the 32 programs): mandelbrot 95.9%, sieve 78.5%, matmul 75.2%, fannkuch 46.3%, coroutines 3.0%, richards 2.2%, lzw 0.3%, everything else 0. 48.9% sits in loops that are not candidates and 36.9% outside any loop of the executing function (straight-line code reached by calls, recursion).
2. **Calls are the first blocker, and they are of every kind.** A call is in the innermost loop of 24 of 32 programs at >= 5% of their bytecodes. Split by callee: other Lua functions (with loops or calls, or over 30 bytecodes; 15 programs), small Lua leaves <= 30 bytecodes (14), `string.*` (8), other C functions (7), `math.*` (6). Calls are the only blocker in 7 programs (bigint 95%, spectralnorm 47%, closures 46%, eventsim 33%, heapsort 11%, coroutines 5%, funcs 5%). Field get/set with a constant key is in 14 programs at >= 5%, SELF in 13, `#` in 11, globals in 10, inner loops in 10, booleans (LOADTRUE/LOADFALSE/NOT/TESTSET) in 7, `return` inside the loop in 6. Almost every hot loop has two or more blockers.
3. **What-if coverage** (loops that would pass the static pre-check; still upper bounds, they would have to type-check): allowing `math.*` calls opens 1 program (bigint 95%); adding small Lua leaf calls opens 5 (spectralnorm 47%, eventsim 33%, closures 30%, heapsort 8%, bigint); adding field get/set, booleans, `#` and in-loop `return` opens 10 (adds nbody 74%, listrec 64%, rbtree 41%, lzw 15%, funcs 7%); adding SELF, `string.*`, any Lua call and inner loops opens 20. No single class reaches three programs on its own: the general form has to take calls, fields and loop nests together.
4. **Rejections and give-ups are few but concentrated.** heapsort's sift loop (70.5% of heapsort) wants 7 integer registers (5 exist); coroutines' rejected loop wants 8. matmul's `sum + ai[k] * b[k][j]` (22.6%) is rejected at the row load `b[k]` (an array element that is a table). Every given-up region in the suites failed at a **store into a table that is growing**: sieve `is_composite[i] = false` into a fresh `{}` (1,380 of 18M stores were outside the array part, i.e. one per resize), bigint `r[i] = ...` (pcs L27/L30), lcs `row[j] = 0`. Each resize is a deopt, each deopt is followed by a re-entry at the next back-edge, so deopts ~ entries and the rule "64 deopts and more than a quarter of entries" gives the region up after 4 of sieve's 118 fill loops; the other 114 x 153K iterations then run in tier 1 (21.4% of sieve, 6.4% of lcs, 4.4% of bigint). Measured per iteration the deopt rate is about 1e-4.
5. **Region entry + exit costs about 27 cycles** (`bench/census/entrycost.lua`, inner loop `s = s + j * i` with 3 live values, cycles:u, 3 x 2^25 inner iterations). Tier 1 runs that loop at 7.6 cycles per iteration, tier 2 at 2.1: break-even is about 5 iterations per entry (n=2 loses 16%, n=4 wins 14%, n=16 wins 49%, n=64 wins 67%). fannkuch's swap loop (fannkuch.lua:24) is entered 5.7M times for 3.4 head executions per entry, and fannkuch's three regions together are entered 7.1M times: at ~27 cycles that is ~190M of fannkuch's 681M cycles (estimate: entry cost depends on the number of live registers; fannkuch with tier 2 off is 744M, so tier 2 still wins overall). mandelbrot: 462K entries, ~12M of 255M cycles (5%).
6. **Functions.** Shares of executed bytecodes, programs at >= 5%:
   - (i) self- or mutually recursive: 10 programs: binarytrees 99.7, fib 100, queens 100, towers 31, template 45.5, json 45.8, listrec 26.8, havlak 14.2, rbtree 10.2, heapsort 9.3.
   - (ii) numeric-heavy (>= 60% arith/compare/move/constants/loop control, called >= 1000 times): 10: nbody 98.9, listrec 68.6 (pointer chasing counts as compare/move: a false positive of the opcode measure), spectralnorm 52.9, json 48.1, rbtree 41.5, towers 31.0, heapsort 10.0, raytrace 5.5, coroutines 9.0, closures 7.1. fib is not in it: calls and returns are 36% of its bytecodes.
   - (iii) small leaves (<= 20 bytecodes, no calls) called from a loop of another function: 14: spectralnorm 52.9, eventsim 36.6, coroutines 35.5, wordfreq 28.9, closures 23.1, richards 12.7, heapsort 11.5, csv 11.3, lzw 11.5, minivm 8.8, havlak 8.3, deltablue 7.6, strings 5.3, listrec 5.1.
   - (iv) methods through SELF with >= 20% of their bytecodes field access on `self`: 9: bounce 89.4, richards 85.4, towers 69.0, deltablue 50.9, coroutines 26.5, raytrace 26.4, minivm 22.6, havlak 8.5, eventsim 8.1.
   - (v) numeric signature (every parameter observed only int/float, result int/float/none, called >= 1000 times): 11: fib 100, queens 100, heapsort 72.6, spectralnorm 52.9, base64 29.6, wordfreq 28.9, raytrace 13.1, closures 11.8, csv 11.3, lzw 11.5, strings 5.3.
   - (vi) recursive and numeric signature: 2 (fib, queens).
   - Call sites almost always see one closure: of the hot call sites in loops, "varying closure" appears only in closures, funcs, havlak, heapsort (comparator passed in), deltablue/raytrace (polymorphic methods), minivm (dispatch table).
7. **One function runs in the interpreter**: minivm's main loop (minivm.lua:80-167, a `repeat ... until` in a function entered 3 times) is never compiled: 36.5% of minivm's bytecodes run in the interpreter. This is the open item "loops closed by a conditional jump in a function entered once" (parked `parked/r1-loop-eq-osr`); one program.

## Answers to the owner's three suspicions, from these numbers

- *Specialize numeric-heavy functions with values in registers*: the function census supports a function-level form more than a loop-level one. Numeric-signature functions are >= 5% in 11 programs, numeric-heavy functions in 10, small leaves called from loops in 14. One specialized body per function with unboxed int/float parameters and results covers self-recursion (fib, queens), leaf calls from loops (spectralnorm, eventsim, closures, heapsort, wordfreq, lzw) and the numeric part of methods. But field access (iv: 9 programs, nbody, bounce, raytrace, richards, deltablue, towers) is where the object-heavy numeric programs are, so the body must also handle `self.x` loads/stores of floats with the shape checked once.
- *Bring recursion back*: only 2 programs have recursive functions with a numeric signature (fib, queens; 100% each). Recursion in general is 10 programs, but 8 of them recurse on tables (binarytrees, json, listrec, havlak, rbtree, template, towers) where unboxed arguments do not apply. A native-recursion tier alone would again help about two programs; as a case of the function-level specialization above it costs nothing extra.
- *More code eligible for loop optimization*: yes, but no single opcode class opens three programs. Calls (any kind) + fields + booleans/`#`/return open 10 programs at >= 5%; with SELF, string calls and loop nests 20. Two cheap items are separate from that: the growing-table store that gives up sieve/lcs/bigint regions (a resize path or a give-up rule per iteration, 3 programs, 4-21% of their bytecodes), and region entry cost (fannkuch; loop nests would amortize it).

## What could not be measured

- Time: all shares are of executed bytecodes, not of cycles. A bytecode in tier 2 costs a fraction of one in tier 1, and a CALL costs many times a MOVE.
- Tier-2 iterations are not counted directly (no counting stencil was added): they are derived as total executions minus tier-1 executions, which also absorbs the few interpreted executions before compilation and the iterations run inside a region before it was given up (sieve's "interp" 3.6% is that).
- `iters/entry` is exact for numeric and generic `for` (head count / FORPREP count) and `while` (head count minus back-jump count); for `repeat` it uses the instruction before the head and is approximate.
- Entry cost is measured on one loop shape (3 live values); regions with more live registers pay more per entry. The per-region cost in fannkuch is an estimate, not a measurement.
- "Locals are numbers throughout" is not recorded per slot; the opcode mix and the argument/result types stand in for it.
- Types of values loaded by GETFIELD/GETTABLE are recorded per site (union over the run), not per iteration; "shape stays constant" is approximated by "the key's hash node index at that site never moved", which is what the tier-1 per-site caches rely on.
- Coroutine resumes re-enter `luaV_execute` and count as an extra function entry in the instrumented interpreter (coroutines, eventsim may show a few extra "from C" entries).

## Tables

## Per program: where executed bytecodes run

Shares of all executed bytecodes (instrumented interpreter counts). (a) tier 2 = bytecodes of compiled regions' bodies not counted by tier 1 (also contains the few iterations interpreted before compilation); (a1) bodies of compiled regions run in tier 1 (entry iteration, exits); (b) candidates rejected / given up; (c) innermost enclosing loop is not a candidate, by its first blocking class (priority call > self > field > global > gfor > alloc > upvalw > other > inner > repeat); (d) outside any loop of the executing function. interp = bytecodes not counted by tier 1 outside compiled regions (run by the interpreter: before compilation, never-compiled functions, exits).

| program | bytecodes (M) | (a) t2 | (a1) | (b) rejected / given up | (c) not candidate | (d) outside loops | interp | hottest loops (own share) |
|:--|--:|--:|--:|:--|:--|--:|--:|:--|
| binarytrees | 99.8 | 0.0 | 0.0 | - | 0.3:  | 99.7 | 0.0 | binarytrees.lua:46 for nc 0%; binarytrees.lua:43 for nc 0% |
| closures | 146.7 | 0.0 | 0.0 | - | 56.9: call 56.9 | 43.1 | 0.0 | closures.lua:52 for nc 14%; closures.lua:29 for nc 8%; closures.lua:44 for nc 7% |
| fannkuch | 209.7 | 46.3 | 23.9 | - | 29.8: inner 23.7, other 6.1 | 0.0 | 0.0 | fannkuch.lua:24 while compiled 55%; fannkuch.lua:21 while nc 17%; fannkuch.lua:17 for compiled 14% |
| fib | 164.2 | 0.0 | 0.0 | - | 0.0:  | 100.0 | 0.0 |  |
| heapsort | 185.9 | 0.0 | 0.0 | rejected: too-many-values 70.5 | 15.8: call 15.8 | 13.7 | 0.0 | heapsort.lua:18 while rejected 70%; heapsort.lua:52 while nc 3%; heapsort.lua:53 while nc 3% |
| json | 62.0 | 0.0 | 0.0 | - | 54.5: call 54.5 | 45.5 | 0.0 | json.lua:101 while nc 17%; json.lua:151 while nc 13%; json.lua:45 for nc 8% |
| mandelbrot | 249.7 | 95.9 | 2.2 | - | 1.9: inner 1.9 | 0.0 | 0.0 | mandelbrot.lua:16 while compiled 98%; mandelbrot.lua:12 for nc 2%; mandelbrot.lua:10 for nc 0% |
| nbody | 184.1 | 0.0 | 0.0 | - | 99.0: call 99.0 | 1.0 | 0.0 | nbody.lua:61 for nc 74%; nbody.lua:57 for nc 24%; nbody.lua:120 for nc 1% |
| richards | 100.4 | 2.2 | 0.7 | given up 0.0 | 24.4: call 23.1, field 1.3 | 72.7 | 0.0 | richards.lua:232 while nc 15%; richards.lua:232 while nc 8%; richards.lua:29 for compiled 3% |
| sieve | 168.3 | 78.5 | 0.0 | given up 21.4 | 0.1:  | 0.0 | 3.6 | sieve.lua:15 for compiled 45%; sieve.lua:22 for compiled 33%; sieve.lua:9 for given-up 21% |
| spectralnorm | 352.7 | 0.0 | 0.0 | - | 47.1: call 47.1 | 52.9 | 0.0 | spectralnorm.lua:14 for nc 24%; spectralnorm.lua:24 for nc 24%; spectralnorm.lua:22 for nc 0% |
| strings | 60.1 | 0.0 | 0.0 | rejected: non-numeric-operand 0.1 | 89.9: call 86.6, gfor 3.3 | 10.0 | 0.0 | strings.lua:64 for nc 76%; strings.lua:24 for nc 10%; strings.lua:39 gfor nc 3% |
| base64 | 71.1 | 0.0 | 0.0 | - | 99.9: call 99.9 | 0.1 | 0.0 | base64.lua:24 while nc 36%; base64.lua:51 for nc 34%; base64.lua:83 for nc 30% |
| bigint | 220.2 | 0.0 | 0.0 | given up 4.4 | 95.5: call 95.5 | 0.1 | 0.0 | bigint.lua:63 for nc 68%; bigint.lua:42 for nc 27%; bigint.lua:25 for given-up 4% |
| bounce | 202.7 | 0.0 | 0.0 | - | 10.5: call 10.5 | 89.5 | 0.0 | bounce.lua:72 for nc 10%; bounce.lua:71 for nc 0%; bounce.lua:63 for nc 0% |
| coroutines | 77.8 | 3.0 | 0.2 | rejected: too-many-values 0.2 | 61.0: call 60.8 | 35.5 | 0.0 | coroutines.lua:169 while nc 23%; coroutines.lua:34 gfor nc 8%; coroutines.lua:26 gfor nc 8% |
| csv | 41.8 | 0.0 | 0.0 | - | 84.7: call 84.7 | 15.3 | 0.0 | csv.lua:52 while nc 42%; csv.lua:31 for nc 19%; csv.lua:106 for nc 10% |
| deltablue | 75.7 | 0.0 | 0.0 | - | 27.8: call 27.8 | 72.2 | 0.0 | deltablue.lua:390 for nc 14%; deltablue.lua:460 while nc 4%; deltablue.lua:499 gfor nc 2% |
| eventsim | 130.8 | 0.0 | 0.0 | - | 44.3: call 44.3 | 55.7 | 0.0 | eventsim.lua:59 while nc 33%; eventsim.lua:34 while nc 5%; eventsim.lua:192 while nc 4% |
| funcs | 71.8 | 0.0 | 0.0 | rejected: non-numeric-operand 0.0 | 41.5: call 34.2, gfor 5.5, global 1.7 | 58.5 | 0.0 | funcs.lua:50 for nc 16%; funcs.lua:21 for nc 5%; funcs.lua:67 for nc 5% |
| havlak | 48.0 | 0.0 | 0.0 | given up 0.4 | 66.0: call 61.9, field 2.8, gfor 1.3 | 33.6 | 0.0 | havlak.lua:227 gfor nc 12%; havlak.lua:248 for nc 12%; havlak.lua:278 gfor nc 8% |
| lcs | 120.1 | 0.0 | 0.0 | given up 6.4 | 93.4: call 93.3 | 0.1 | 0.0 | lcs.lua:97 for nc 58%; lcs.lua:60 for nc 34%; lcs.lua:53 for given-up 6% |
| listrec | 141.9 | 0.0 | 0.0 | - | 63.9: field 62.3, call 1.6 | 36.1 | 0.0 | listrec.lua:40 while nc 60%; listrec.lua:31 while nc 2%; listrec.lua:62 while nc 2% |
| lzw | 73.1 | 0.3 | 0.0 | - | 88.2: call 88.2 | 11.5 | 0.0 | lzw.lua:46 for nc 56%; lzw.lua:79 for nc 16%; lzw.lua:23 for nc 15% |
| matmul | 246.0 | 75.2 | 0.4 | rejected: conflict 0.4; rejected: non-numeric-operand 22.6 | 1.2: inner 0.7, call 0.5 | 0.3 | 0.0 | matmul.lua:63 for compiled 75%; matmul.lua:43 for rejected 23%; matmul.lua:60 for nc 1% |
| minivm | 172.2 | 0.0 | 0.0 | given up 0.0 | 57.6: call 57.5 | 42.4 | 36.5 | minivm.lua:87 repeat nc 36%; minivm.lua:247 while nc 21%; minivm.lua:227 for nc 0% |
| queens | 220.7 | 0.0 | 0.0 | given up 0.0 | 94.0: call 94.0 | 6.0 | 0.0 | queens.lua:30 for nc 94%; queens.lua:24 for nc 0%; queens.lua:14 for given-up 0% |
| raytrace | 85.9 | 0.0 | 0.0 | - | 11.8: call 11.8 | 88.2 | 0.0 | raytrace.lua:104 for nc 8%; raytrace.lua:158 for nc 4%; raytrace.lua:157 for nc 0% |
| rbtree | 116.6 | 0.0 | 0.0 | - | 70.0: field 61.6, call 8.3 | 30.0 | 0.0 | rbtree.lua:20 while nc 25%; rbtree.lua:20 while nc 15%; rbtree.lua:78 while nc 14% |
| template | 38.6 | 0.0 | 0.0 | - | 84.5: call 84.5 | 15.5 | 0.0 | template.lua:74 for nc 41%; template.lua:62 for nc 15%; template.lua:64 gfor nc 12% |
| towers | 128.0 | 0.0 | 0.0 | - | 0.0:  | 100.0 | 0.0 | towers.lua:59 while nc 0%; towers.lua:42 for nc 0%; towers.lua:70 for nc 0% |
| wordfreq | 74.8 | 0.0 | 0.0 | - | 49.2: call 48.2, gfor 1.0 | 50.8 | 0.1 | wordfreq.lua:43 for nc 37%; wordfreq.lua:65 gfor nc 9%; wordfreq.lua:98 for nc 2% |

## Opportunity map: blocking causes of non-candidate loops

Per cause: programs where loops (bytecodes attributed to their innermost loop) contain an opcode of that class; 'any' = the loop has this cause among others, 'sole' = it is the only cause. Sorted by the number of programs with 'any' >= 5%.

| cause | programs any>=5% | programs sole>=5% | programs: any% / sole% (>= 1%) |
|:--|--:|--:|:--|
| call | 24 | 7 | base64 100/0, nbody 99/1, bigint 96/95, queens 94/0, lcs 93/0, lzw 88/0, strings 87/0, csv 85/0, template 84/0, havlak 62/0, coroutines 61/5, minivm 57/0, closures 57/46, json 55/0, wordfreq 48/0, spectralnorm 47/47, eventsim 44/33, funcs 34/5, deltablue 28/0, richards 23/0, heapsort 16/11, raytrace 12/0, bounce 11/0, rbtree 8/0, listrec 2/0 |
| call:lua | 15 | 1 | queens 94/0, lzw 72/0, havlak 45/0, template 45/0, json 27/0, funcs 22/3, csv 22/0, minivm 21/0, closures 16/16, raytrace 12/0, bounce 11/0, deltablue 9/0, richards 8/0, eventsim 6/0, rbtree 5/0, heapsort 3/3, nbody 1/1 |
| call:leaf | 14 | 4 | havlak 50/0, spectralnorm 47/47, coroutines 46/0, eventsim 40/33, wordfreq 37/0, closures 36/30, deltablue 25/0, richards 23/0, funcs 23/2, csv 19/0, lzw 15/0, heapsort 13/8, strings 10/0, rbtree 8/0, template 5/0, raytrace 4/0, listrec 2/0 |
| field | 14 | 1 | nbody 98/0, strings 77/0, csv 76/0, rbtree 65/39, listrec 64/2, havlak 58/0, minivm 57/0, template 49/0, wordfreq 37/0, coroutines 30/0, richards 24/1, funcs 16/0, eventsim 11/0, deltablue 9/0, raytrace 4/0, heapsort 3/0 |
| self | 13 | 0 | lcs 93/0, lzw 72/0, csv 62/0, wordfreq 46/0, havlak 35/0, coroutines 30/0, deltablue 26/0, template 23/0, richards 23/0, raytrace 12/0, bounce 11/0, rbtree 8/0, eventsim 6/0 |
| other:len | 11 | 0 | lzw 87/0, csv 75/0, base64 70/0, json 54/0, template 50/0, havlak 48/0, wordfreq 38/0, deltablue 12/0, strings 10/0, funcs 9/0, closures 6/0, coroutines 5/0 |
| inner | 10 | 1 | csv 47/0, template 41/0, minivm 36/0, fannkuch 30/24, nbody 24/0, rbtree 23/0, havlak 12/0, json 11/0, richards 8/0, coroutines 7/0, heapsort 2/0, mandelbrot 2/2, deltablue 1/0 |
| global | 10 | 0 | csv 81/0, strings 77/0, template 68/0, minivm 57/0, wordfreq 39/0, havlak 30/0, json 26/0, lzw 17/0, deltablue 10/0, eventsim 9/0, closures 5/0, heapsort 2/0, funcs 2/2 |
| call:string | 8 | 0 | base64 100/0, lcs 93/0, csv 81/0, strings 77/0, lzw 73/0, template 64/0, wordfreq 46/0, json 43/0 |
| alloc | 8 | 0 | csv 76/0, lzw 72/0, minivm 57/0, template 49/0, wordfreq 37/0, base64 36/0, havlak 17/0, strings 10/0, coroutines 5/0, heapsort 3/0, deltablue 1/0 |
| other:bool | 7 | 0 | queens 94/0, listrec 60/0, csv 52/0, lcs 35/0, havlak 12/0, fannkuch 6/0, rbtree 5/0, deltablue 4/0 |
| call:C | 7 | 1 | csv 76/0, template 68/0, coroutines 31/5, json 27/0, havlak 24/0, funcs 22/0, deltablue 8/0, closures 5/0 |
| call:math | 6 | 1 | nbody 98/0, bigint 95/95, base64 70/0, lcs 58/0, wordfreq 37/0, csv 19/0, eventsim 5/0, raytrace 4/0, havlak 1/0 |
| other:return | 6 | 0 | listrec 60/0, csv 47/0, json 43/0, minivm 36/0, havlak 19/0, template 15/0, deltablue 4/0 |
| gfor | 5 | 0 | havlak 59/1, template 27/0, coroutines 26/0, wordfreq 10/0, funcs 8/1, deltablue 5/0, strings 3/3, json 2/0 |
| other:misc | 4 | 0 | template 27/0, lzw 16/0, json 16/0, funcs 6/0, closures 5/0, csv 3/0 |
| call:cold | 4 | 0 | minivm 57/0, csv 52/0, json 26/0, lzw 16/0, deltablue 5/0, eventsim 4/0, heapsort 2/0, wordfreq 2/0 |
| upvalw | 2 | 0 | coroutines 30/0, base64 30/0 |
| call:mixed | 1 | 0 | template 41/0 |
| repeat | 1 | 0 | minivm 36/0, fannkuch 3/0, deltablue 1/0 |
| notcompiled | 1 | 0 | minivm 37/0 |

## What-if: share of bytecodes in not-candidate loops that would pass the static pre-check if these classes were allowed

(The loop would still have to type-check: these are upper bounds for tier-2 coverage.)

| program | W1 calls to math.* | W2 W1 + small Lua leaf calls | W3 W2 + field get/set, booleans, #, return | W4 W3 + SELF, string.* and any Lua call, inner loops |
|:--|--:|--:|--:|--:|
| binarytrees | 0.0 | 0.0 | 0.0 | 0.3 |
| closures | 0.0 | 29.8 | 35.7 | 52.1 |
| fannkuch | 0.0 | 0.0 | 0.0 | 27.0 |
| fib | 0.0 | 0.0 | 0.0 | 0.0 |
| heapsort | 0.0 | 8.4 | 8.4 | 12.6 |
| json | 0.0 | 0.0 | 0.0 | 9.9 |
| mandelbrot | 0.0 | 0.0 | 0.0 | 1.9 |
| nbody | 0.0 | 0.0 | 74.1 | 99.0 |
| richards | 0.0 | 0.0 | 1.3 | 24.4 |
| sieve | 0.0 | 0.0 | 0.0 | 0.1 |
| spectralnorm | 0.0 | 47.0 | 47.0 | 47.1 |
| strings | 0.0 | 0.0 | 0.0 | 0.0 |
| base64 | 0.0 | 0.0 | 0.0 | 33.9 |
| bigint | 95.4 | 95.4 | 95.4 | 95.5 |
| bounce | 0.0 | 0.0 | 0.0 | 10.5 |
| coroutines | 0.0 | 0.0 | 0.0 | 0.0 |
| csv | 0.0 | 0.0 | 0.0 | 0.0 |
| deltablue | 0.0 | 0.0 | 0.0 | 14.6 |
| eventsim | 0.0 | 33.4 | 33.4 | 35.4 |
| funcs | 0.0 | 2.0 | 6.6 | 10.0 |
| havlak | 0.0 | 0.0 | 2.1 | 2.2 |
| lcs | 0.0 | 0.0 | 0.0 | 93.3 |
| listrec | 0.0 | 0.0 | 63.8 | 63.8 |
| lzw | 0.0 | 0.0 | 14.8 | 14.8 |
| matmul | 0.0 | 0.2 | 0.2 | 0.9 |
| minivm | 0.0 | 0.0 | 0.0 | 0.1 |
| queens | 0.0 | 0.0 | 0.0 | 94.0 |
| raytrace | 0.0 | 0.0 | 0.0 | 11.8 |
| rbtree | 0.0 | 0.0 | 41.2 | 70.0 |
| template | 0.0 | 0.0 | 0.0 | 8.2 |
| towers | 0.0 | 0.0 | 0.0 | 0.0 |
| wordfreq | 0.0 | 0.0 | 0.1 | 0.1 |
| programs >= 5% | 1 | 5 | 10 | 20 |

## Function census shares (i)-(vi)

(i) self- or mutually recursive; (ii) >= 60% arith/compare/move/constant/loop-control bytecodes and called at least 1000 times from Lua code; (iii) leaf, <= 20 bytecodes, called from a loop of another function; (iv) called through SELF with >= 20% of executed bytecodes GETFIELD/SETFIELD on register 0 (self). Shares of executed bytecodes inside those functions (bodies only).

(v) numeric signature: every parameter observed only as int/float and the first result int/float/absent, called at least 1000 times from Lua; (vi) = (i) and (v).

| program | (i) recursive | (ii) numeric-heavy | (iii) small leaf from loops | (iv) self-field methods | (v) numeric signature | (vi) recursive + numeric signature |
|:--|--:|--:|--:|--:|--:|--:|
| binarytrees | 99.7 | 0.0 | 0.0 | 0.0 | 0.0 | 0.0 |
| closures | 0.0 | 7.1 | 23.1 | 0.0 | 11.8 | 0.0 |
| fannkuch | 0.0 | 0.0 | 0.0 | 0.0 | 0.0 | 0.0 |
| fib | 100.0 | 0.0 | 0.0 | 0.0 | 100.0 | 100.0 |
| heapsort | 9.3 | 10.0 | 11.5 | 0.0 | 72.6 | 0.0 |
| json | 45.8 | 48.1 | 0.0 | 0.0 | 0.0 | 0.0 |
| mandelbrot | 0.0 | 0.0 | 0.0 | 0.0 | 0.0 | 0.0 |
| nbody | 0.0 | 98.9 | 0.0 | 0.0 | 0.0 | 0.0 |
| richards | 0.0 | 3.5 | 12.7 | 85.4 | 3.5 | 0.0 |
| sieve | 0.0 | 0.0 | 0.0 | 0.0 | 0.0 | 0.0 |
| spectralnorm | 0.0 | 52.9 | 52.9 | 0.0 | 52.9 | 0.0 |
| strings | 0.0 | 0.0 | 5.3 | 0.0 | 5.3 | 0.0 |
| base64 | 0.0 | 0.0 | 0.0 | 0.0 | 29.6 | 0.0 |
| bigint | 0.0 | 4.5 | 0.0 | 0.0 | 0.0 | 0.0 |
| bounce | 0.0 | 0.0 | 0.0 | 89.4 | 0.0 | 0.0 |
| coroutines | 0.0 | 9.0 | 35.5 | 26.5 | 3.9 | 0.0 |
| csv | 0.0 | 0.0 | 11.3 | 0.0 | 11.3 | 0.0 |
| deltablue | 0.0 | 0.0 | 7.6 | 50.9 | 0.0 | 0.0 |
| eventsim | 0.0 | 0.0 | 36.6 | 8.1 | 2.3 | 0.0 |
| funcs | 0.2 | 4.7 | 3.4 | 0.0 | 2.1 | 0.0 |
| havlak | 14.2 | 0.1 | 8.3 | 8.5 | 0.1 | 0.0 |
| lcs | 0.0 | 0.0 | 0.1 | 0.0 | 0.1 | 0.0 |
| listrec | 26.8 | 68.6 | 5.1 | 0.0 | 0.0 | 0.0 |
| lzw | 0.0 | 0.0 | 11.5 | 0.0 | 11.5 | 0.0 |
| matmul | 0.0 | 0.1 | 0.1 | 0.0 | 0.1 | 0.0 |
| minivm | 0.0 | 0.4 | 8.8 | 22.6 | 0.4 | 0.0 |
| queens | 100.0 | 0.0 | 0.0 | 0.0 | 100.0 | 100.0 |
| raytrace | 4.9 | 5.5 | 0.6 | 26.4 | 13.1 | 0.0 |
| rbtree | 10.2 | 41.5 | 2.9 | 0.5 | 4.2 | 0.0 |
| template | 45.5 | 0.0 | 4.8 | 0.0 | 4.8 | 0.0 |
| towers | 31.0 | 31.0 | 0.0 | 69.0 | 0.0 | 0.0 |
| wordfreq | 0.0 | 0.0 | 28.9 | 0.0 | 28.9 | 0.0 |

## Functions with >= 1% of a program's bytecodes

mix = % of the function's executed bytecodes: arith/cmp/move/ctl/field/global/upv/array/call/ret/alloc/other; num% = arith+cmp+move+ctl; args/result: observed types at entry/return (int, flt, num = int|flt, tab, or the mix).

| program | function | share | outside own loops % | mix | num% | args -> result | how called | size | entries | bc/entry | leaf |
|:--|:--|--:|--:|:--|--:|:--|:--|--:|--:|--:|:--|
| binarytrees | binarytrees.lua:4 | 51.4 | 100 | 6/13/25/0/0/0/12/0/12/13/19/0 | 44 | (int) -> tab | self-rec 99%; from loop 1%; upval 99%; local 1%; same closure | 21 | 6444382 | 8.0 |  |
| binarytrees | binarytrees.lua:15 | 48.3 | 100 | 13/13/13/0/0/0/13/20/13/13/0/0 | 40 | (tab) -> int | self-rec 99%; from loop 1%; upval 99%; local 1%; same closure | 18 | 6444382 | 7.5 |  |
| closures | closures.lua:51 | 18.0 | 22 | 0/0/35/17/0/0/17/13/13/4/0/0 | 52 | (int) -> int | from C/meta 1150000 | 12 | 1150000 | 23.0 |  |
| closures | closures.lua:71 | 17.3 | 0 | 31/2/17/13/0/0/3/15/19/0/0/0 | 62 | (int,int) -> - | from loop 100%; local 100%; same closure | 142 | 115 | 220336.0 |  |
| closures | closures.lua:8 | 11.8 | 100 | 17/0/0/0/0/0/67/0/0/17/0/0 | 17 | () -> int | from loop 100%; local 100%; varying closure | 8 | 2875000 | 6.0 | leaf |
| closures | closures.lua:27 | 7.8 | 0 | 0/0/20/20/0/0/0/40/20/0/0/0 | 40 | (tab,fun) -> tab | upval 100%; same closure | 13 | 230 | 50006.0 |  |
| closures | closures.lua:66 | 7.8 | 100 | 0/0/0/0/0/0/40/0/20/0/0/40 | 0 | () -> - | from loop 100%; local 100%; varying closure | 7 | 2300000 | 5.0 |  |
| closures | closures.lua:42 | 7.1 | 0 | 0/0/50/17/0/0/0/17/17/0/0/0 | 67 | (tab,fun,int) -> int | upval 100%; same closure | 13 | 230 | 45126.0 |  |
| closures | closures.lua:57 | 6.7 | 29 | 12/0/24/15/0/15/0/0/15/3/0/18 | 50 | () -> int | from loop 100%; upval 100%; same closure | 18 | 287500 | 34.0 |  |
| closures | closures.lua:33 | 5.9 | 0 | 7/13/27/13/0/0/0/20/13/0/0/7 | 60 | (tab,fun) -> tab | upval 100%; same closure | 19 | 115 | 75126.0 |  |
| closures | closures.lua:69 | 4.7 | 100 | 50/0/0/0/0/0/0/0/0/50/0/0 | 50 | (int,int) -> int | upval 100%; from C/meta 1150000; same closure | 4 | 3450000 | 2.0 | leaf |
| closures | closures.lua:78 | 3.9 | 100 | 60/0/0/0/0/0/20/0/0/20/0/0 | 60 | (int) -> int | from loop 100%; local 100%; varying closure | 9 | 1150000 | 5.0 | leaf |
| closures | closures.lua:79 | 3.1 | 100 | 25/25/25/0/0/0/0/0/0/25/0/0 | 75 | (int) -> bool | from loop 100%; local 100%; varying closure | 8 | 1150000 | 4.0 | leaf |
| closures | closures.lua:98 | 2.4 | 100 | 33/0/0/0/0/0/33/0/0/33/0/0 | 33 | (int) -> int | from loop 100%; local 100%; varying closure | 5 | 1150000 | 3.0 | leaf |
| closures | closures.lua:84 | 1.6 | 100 | 50/0/0/0/0/0/0/0/0/50/0/0 | 50 | (int) -> int | from C/meta 1150000 | 4 | 1150000 | 2.0 | leaf |
| closures | closures.lua:6 | 1.2 | 100 | 0/0/33/0/0/0/0/0/0/33/33/0 | 33 | (int,int) -> fun | from loop 100%; upval 100%; same closure | 4 | 575115 | 3.0 | leaf |
| fannkuch | fannkuch.lua:5 | 100.0 | 0 | 18/14/10/16/0/0/0/42/0/0/0/0 | 58 | (int) -> int | from loop 67%; local 100%; same closure | 107 | 3 | 69889697.0 | leaf |
| fib | fib.lua:4 | 100.0 | 100 | 27/18/0/0/0/0/18/0/18/18/0/0 | 45 | (int) -> int | self-rec 100%; upval 100%; local 0%; same closure | 15 | 29860703 | 5.5 |  |
| heapsort | heapsort.lua:14 | 72.6 | 3 | 13/21/6/5/0/0/27/27/0/0/0/0 | 46 | (int,int) -> - | from loop 100%; local 100%; varying closure | 37 | 674997 | 200.0 | leaf |
| heapsort | heapsort.lua:43 | 9.3 | 0 | 14/18/23/10/0/0/0/24/12/0/0/0 | 64 | (tab,int,int,fun) -> - | self-rec 100%; from loop 0%; upval 100%; local 0%; same closure | 125 | 10558 | 1632.0 |  |
| heapsort | heapsort.lua:104 | 9.0 | 100 | 0/25/12/0/50/0/0/0/0/12/0/0 | 38 | (tab,tab) -> bool | from loop 100%; local 100%; from C/meta 112497; varying closure | 19 | 2081209 | 8.0 | leaf |
| heapsort | heapsort.lua:13 | 2.8 | 0 | 9/0/30/13/0/0/0/35/13/0/0/0 | 52 | (tab,int) -> - | from loop 100%; local 100%; same closure | 29 | 3 | 1725004.0 |  |
| heapsort | heapsort.lua:80 | 2.1 | 0 | 14/14/14/14/0/0/0/29/14/0/0/0 | 57 | (tab,int,fun) -> - | from loop 100%; local 100%; same closure | 24 | 6 | 656248.0 |  |
| heapsort | heapsort.lua:7 | 1.8 | 100 | 33/0/0/0/0/0/50/0/0/17/0/0 | 33 | () -> int | from loop 100%; local 100%; same closure | 9 | 562500 | 6.0 | leaf |
| heapsort | heapsort.lua:0 | 1.7 | 0 | 18/0/18/18/7/0/0/18/18/0/4/0 | 54 | () -> - |  | 116 | 1 | 3150196.0 |  |
| json | json.lua:96 | 27.9 | 3 | 17/24/21/7/0/0/12/3/12/1/1/2 | 68 | (str,int) -> str | from loop 67%; upval 100%; same closure | 93 | 222481 | 77.7 |  |
| json | json.lua:145 | 13.6 | 5 | 6/7/47/1/0/0/16/4/16/0/1/2 | 61 | (str,int) -> tab | mutual-rec; upval 100%; same closure | 97 | 29637 | 283.9 |  |
| json | json.lua:21 | 11.5 | 100 | 19/0/12/0/6/6/6/19/6/6/0/19 | 31 | (str,tab) -> - | from loop 67%; upval 100%; same closure | 19 | 444962 | 16.0 |  |
| json | json.lua:40 | 11.4 | 17 | 11/7/17/8/1/0/10/21/10/1/0/13 | 43 | (tab,tab) -> - | mutual-rec; upval 100%; same closure | 60 | 88948 | 79.3 |  |
| json | json.lua:89 | 8.0 | 100 | 14/0/43/0/0/0/14/0/14/14/0/0 | 57 | (str,int) -> int | from loop 94%; upval 100%; same closure | 9 | 711547 | 7.0 |  |
| json | json.lua:62 | 7.5 | 100 | 1/20/26/9/0/9/8/1/17/9/0/1 | 56 | (int|flt|tab|str|bool,tab) -> - | mutual-rec; from loop 100%; upval 100%; same closure | 50 | 415362 | 11.2 |  |
| json | json.lua:226 | 6.6 | 64 | 19/14/11/3/4/8/7/5/19/5/0/7 | 46 | (int|flt|tab|str|bool) -> int | self-rec 100%; from loop 0%; upval 100%; local 0%; same closure | 78 | 207681 | 19.7 |  |
| json | json.lua:29 | 4.1 | 100 | 6/15/27/5/6/6/6/6/12/6/0/6 | 53 | (num,tab) -> - | upval 100%; same closure | 30 | 148074 | 17.0 |  |
| json | json.lua:169 | 3.9 | 100 | 1/33/33/0/0/0/16/0/16/1/0/0 | 67 | (str,int) -> bool | mutual-rec; from loop 100%; upval 100%; same closure | 55 | 207681 | 11.7 |  |
| json | json.lua:129 | 2.8 | 10 | 8/7/44/3/0/0/15/3/15/1/1/3 | 62 | (str,int) -> tab | mutual-rec; upval 100%; same closure | 57 | 14837 | 115.3 |  |
| json | json.lua:124 | 1.7 | 100 | 7/0/43/0/0/7/14/0/21/7/0/0 | 50 | (str,int) -> num | upval 100%; same closure | 16 | 74037 | 14.0 |  |
| mandelbrot | mandelbrot.lua:6 | 100.0 | 0 | 74/17/1/8/0/0/0/0/0/0/0/0 | 100 | (int,int) -> int | local 100%; same closure | 63 | 1 | 249708056.0 | leaf |
| nbody | nbody.lua:55 | 98.9 | 1 | 53/0/4/4/32/0/2/3/2/0/0/0 | 61 | (tab,int,flt) -> - | from loop 100%; local 100%; same closure | 100 | 350000 | 520.0 |  |
| nbody | nbody.lua:0 | 1.1 | 0 | 0/0/67/17/0/0/0/0/17/0/0/0 | 83 | () -> - |  | 134 | 1 | 2100102.0 |  |
| richards | richards.lua:230 | 23.1 | 0 | 0/18/0/9/57/0/0/0/15/0/0/0 | 28 | (tab) -> - | SELF 100%; same closure | 20 | 20 | 1156811.0 |  |
| richards | richards.lua:84 | 14.5 | 100 | 0/12/20/2/45/0/0/0/20/0/0/0 | 35 | (tab) -> - | from loop 100%; SELF 100%; same closure | 25 | 1315800 | 11.1 |  |
| richards | richards.lua:76 | 12.7 | 100 | 0/42/0/0/42/0/0/0/0/17/0/0 | 42 | (tab) -> bool | from loop 100%; SELF 100%; same closure | 10 | 2132080 | 6.0 | leaf |
| richards | richards.lua:170 | 8.2 | 100 | 5/23/3/1/50/0/8/2/8/0/0/0 | 31 | (tab,tab|nil) -> - | SELF 100%; varying closure | 53 | 465040 | 17.7 |  |
| richards | richards.lua:80 | 6.5 | 100 | 0/40/0/0/40/0/0/0/0/20/0/0 | 40 | (tab) -> bool | SELF 100%; same closure | 10 | 1315800 | 5.0 | leaf |
| richards | richards.lua:264 | 6.5 | 100 | 7/7/7/0/64/0/0/7/7/0/0/0 | 21 | (tab,tab) -> - | SELF 100%; same closure | 20 | 464920 | 14.0 |  |
| richards | richards.lua:98 | 3.8 | 100 | 0/20/0/0/56/0/0/0/12/12/0/0 | 20 | (tab,tab,tab) -> tab | SELF 100%; same closure | 18 | 464920 | 8.3 |  |
| richards | richards.lua:27 | 3.5 | 17 | 34/11/6/18/0/0/14/11/0/3/0/3 | 69 | (int) -> int | upval 100%; same closure | 21 | 99840 | 35.5 | leaf |
| richards | richards.lua:131 | 3.5 | 100 | 0/26/5/0/53/0/0/0/16/0/0/0 | 32 | (tab,tab|nil) -> - | from C/meta 557680 | 22 | 557680 | 6.3 |  |
| richards | richards.lua:114 | 3.4 | 100 | 18/12/0/0/41/0/15/0/15/0/0/0 | 29 | (tab,nil) -> - | from C/meta 200000 | 40 | 200000 | 17.0 |  |
| richards | richards.lua:259 | 2.3 | 100 | 0/0/0/0/60/0/0/0/20/20/0/0 | 0 | (tab) -> tab | SELF 100%; same closure | 6 | 464960 | 5.0 |  |
| richards | richards.lua:147 | 2.2 | 48 | 9/15/7/12/39/0/6/9/4/0/0/0 | 42 | (tab,tab|nil) -> - | from C/meta 93080 | 38 | 93080 | 23.3 |  |
| richards | richards.lua:44 | 2.0 | 89 | 0/30/10/0/40/0/0/0/0/20/0/0 | 40 | (tab,tab|nil) -> tab | SELF 100%; same closure | 14 | 402280 | 5.1 | leaf |
| richards | richards.lua:243 | 2.0 | 100 | 0/20/0/0/50/0/0/10/10/10/0/0 | 20 | (tab,int) -> tab | SELF 100%; same closure | 17 | 199980 | 10.0 |  |
| richards | richards.lua:67 | 1.8 | 100 | 0/0/33/0/50/0/0/0/0/17/0/0 | 33 | (tab) -> - | SELF 100%; same closure | 6 | 295220 | 6.0 | leaf |
| richards | richards.lua:253 | 1.7 | 100 | 11/0/0/0/67/0/0/0/11/11/0/0 | 11 | (tab) -> tab|nil | SELF 100%; same closure | 11 | 185940 | 9.0 |  |
| sieve | sieve.lua:6 | 100.0 | 0 | 1/11/0/44/0/0/0/44/0/0/0/0 | 56 | (int) -> int | from loop 100%; local 100%; same closure | 39 | 118 | 1426609.5 | leaf |
| spectralnorm | spectralnorm.lua:5 | 52.9 | 100 | 78/0/11/0/0/0/0/0/0/11/0/0 | 89 | (int,int) -> flt | from loop 100%; upval 100%; same closure | 17 | 20736000 | 9.0 | leaf |
| spectralnorm | spectralnorm.lua:20 | 23.5 | 0 | 25/0/25/13/0/0/12/13/12/0/0/0 | 63 | (tab,tab,int) -> - | upval 100%; same closure | 22 | 20 | 4152245.0 |  |
| spectralnorm | spectralnorm.lua:10 | 23.5 | 0 | 25/0/25/13/0/0/12/13/12/0/0/0 | 63 | (tab,tab,int) -> - | upval 100%; same closure | 22 | 20 | 4152245.0 |  |
| strings | strings.lua:60 | 75.8 | 0 | 25/11/18/6/12/12/0/6/12/0/0/0 | 59 | (str) -> str | from loop 100%; local 100%; same closure | 39 | 200 | 227601.3 |  |
| strings | strings.lua:21 | 9.7 | 0 | 20/13/3/8/0/0/21/14/7/0/1/14 | 44 | (int) -> - | from loop 100%; local 100%; same closure | 41 | 200 | 28981.0 |  |
| strings | strings.lua:15 | 5.3 | 100 | 50/0/0/0/0/0/38/0/0/12/0/0 | 50 | (int) -> int | from loop 100%; upval 100%; same closure | 13 | 400000 | 8.0 | leaf |
| strings | strings.lua:52 | 4.7 | 100 | 0/0/29/0/14/14/0/0/14/14/14/0 | 29 | (str,str) -> str | from C/meta 400000 | 8 | 400000 | 7.0 |  |
| strings | strings.lua:36 | 3.4 | 0 | 20/20/0/0/0/0/0/40/19/0/0/0 | 41 | (str) -> int | from loop 100%; local 100%; same closure | 37 | 200 | 10287.0 |  |
| base64 | base64.lua:20 | 36.5 | 0 | 38/3/5/3/0/0/22/14/11/0/3/3 | 49 | (str) -> - | from loop 100%; local 100%; same closure | 136 | 1687 | 15371.6 |  |
| base64 | base64.lua:47 | 33.5 | 0 | 35/3/6/3/0/0/24/15/12/0/0/3 | 47 | (str) -> - | from loop 100%; local 100%; same closure | 95 | 1687 | 14126.2 |  |
| base64 | base64.lua:80 | 29.6 | 0 | 30/0/0/10/0/0/40/10/10/0/0/0 | 40 | (int) -> - | from loop 100%; local 100%; same closure | 24 | 1680 | 12509.7 |  |
| bigint | bigint.lua:53 | 68.0 | 0 | 44/0/6/6/0/0/19/19/6/0/0/0 | 56 | (tab,tab) -> tab | from loop 87%; upval 87%; local 13%; same closure | 80 | 45 | 3327082.1 |  |
| bigint | bigint.lua:38 | 27.2 | 0 | 33/0/8/8/0/0/25/17/8/0/0/0 | 50 | (tab,int) -> tab | from loop 100%; upval 100%; same closure | 41 | 4937 | 12142.4 |  |
| bigint | bigint.lua:21 | 4.5 | 1 | 20/24/8/12/0/0/12/24/0/0/0/0 | 64 | (tab,tab) -> tab | from loop 100%; upval 100%; local 0%; same closure | 43 | 7452 | 1315.5 |  |
| bounce | bounce.lua:19 | 89.4 | 100 | 28/9/2/0/40/0/19/0/0/2/0/0 | 40 | (tab) -> bool | from loop 100%; SELF 100%; same closure | 90 | 4200000 | 43.1 | leaf |
| bounce | bounce.lua:60 | 10.5 | 0 | 1/20/1/20/20/0/0/20/20/0/0/0 | 41 | (int,int) -> int | from loop 90%; local 100%; same closure | 98 | 10 | 2137580.8 |  |
| coroutines | coroutines.lua:168 | 29.9 | 0 | 17/13/4/4/30/0/22/0/9/0/0/0 | 39 | () -> - | from C/meta 20700 | 49 | 20700 | 1121.7 |  |
| coroutines | coroutines.lua:118 | 17.2 | 100 | 8/8/0/0/61/0/0/15/0/8/0/0 | 16 | (tab) -> tab|nil|oth | from loop 100%; SELF 100%; same closure | 18 | 1041000 | 12.8 | leaf |
| coroutines | coroutines.lua:113 | 9.2 | 100 | 14/0/0/0/57/0/0/14/0/14/0/0 | 14 | (tab,tab|oth) -> - | from loop 100%; SELF 100%; same closure | 8 | 1020700 | 7.0 | leaf |
| coroutines | coroutines.lua:32 | 8.4 | 0 | 0/15/23/0/0/0/23/0/38/0/0/0 | 38 | () -> - | from C/meta 500350 | 15 | 500350 | 13.0 |  |
| coroutines | coroutines.lua:24 | 7.7 | 0 | 0/0/17/0/0/0/33/0/50/0/0/0 | 17 | () -> - | from C/meta 1000050 | 12 | 1000050 | 6.0 |  |
| coroutines | coroutines.lua:16 | 5.1 | 0 | 0/0/25/25/0/0/25/0/25/0/0/0 | 50 | () -> - | from C/meta 1000050 | 9 | 1000050 | 4.0 |  |
| coroutines | coroutines.lua:71 | 5.1 | 100 | 25/25/25/0/0/0/0/0/0/25/0/0 | 75 | (int) -> bool | from loop 100%; upval 100%; varying closure | 8 | 1000000 | 4.0 | leaf |
| coroutines | coroutines.lua:53 | 4.7 | 0 | 14/14/2/0/0/0/15/14/15/0/1/27 | 29 | () -> - | from C/meta 31350 | 29 | 31350 | 116.7 |  |
| coroutines | coroutines.lua:42 | 4.5 | 0 | 29/0/14/0/0/0/29/0/29/0/0/0 | 43 | () -> - | from C/meta 500350 | 16 | 500350 | 7.0 |  |
| coroutines | coroutines.lua:70 | 3.9 | 100 | 67/0/0/0/0/0/0/0/0/33/0/0 | 67 | (int) -> int | from loop 100%; upval 100%; varying closure | 6 | 1000000 | 3.0 | leaf |
| coroutines | coroutines.lua:68 | 3.5 | 0 | 57/0/2/20/0/0/0/19/1/0/0/1 | 79 | (int) -> int | from loop 100%; local 100%; same closure | 43 | 50 | 53812.0 |  |
| csv | csv.lua:49 | 52.7 | 1 | 14/11/30/4/16/0/0/4/16/1/1/4 | 59 | (str,int) -> tab | from loop 100%; upval 100%; same closure | 97 | 112028 | 196.8 |  |
| csv | csv.lua:28 | 19.0 | 0 | 13/0/15/1/8/8/20/6/20/0/3/6 | 30 | (int) -> str | from loop 100%; local 100%; same closure | 98 | 28 | 284015.0 |  |
| csv | csv.lua:9 | 11.3 | 100 | 43/0/0/0/0/0/43/0/0/14/0/0 | 43 | (int) -> int | from loop 100%; upval 100%; same closure | 11 | 672000 | 7.0 | leaf |
| csv | csv.lua:97 | 10.0 | 0 | 17/5/5/3/32/8/0/19/11/0/0/0 | 30 | (tab) -> tab | from loop 100%; local 100%; same closure | 76 | 28 | 148866.7 |  |
| csv | csv.lua:21 | 3.8 | 100 | 0/14/31/0/18/0/0/0/18/14/4/0 | 45 | (str) -> str | from loop 100%; upval 100%; local 0%; same closure | 15 | 224196 | 7.0 |  |
| csv | csv.lua:85 | 3.2 | 0 | 8/8/42/8/0/0/8/8/8/0/0/8 | 67 | (str) -> tab | from loop 100%; local 100%; same closure | 20 | 28 | 48017.0 |  |
| deltablue | deltablue.lua:367 | 26.6 | 100 | 0/11/0/11/56/0/11/0/0/11/0/0 | 22 | (tab) -> - | SELF 100%; from C/meta 2200000; same closure | 14 | 2244000 | 9.0 | leaf |
| deltablue | deltablue.lua:387 | 14.4 | 2 | 0/0/1/25/25/0/0/25/25/0/0/0 | 25 | (tab) -> - | from loop 100%; SELF 100%; same closure | 10 | 30800 | 353.4 |  |
| deltablue | deltablue.lua:343 | 10.1 | 100 | 13/7/0/7/60/0/7/0/0/7/0/0 | 27 | (tab) -> - | SELF 100%; from C/meta 444400; same closure | 30 | 511280 | 15.0 | leaf |
| deltablue | deltablue.lua:458 | 5.0 | 15 | 0/11/18/4/25/4/0/0/21/3/6/7 | 34 | (tab,tab,int) -> bool | SELF 100%; same closure | 33 | 112200 | 33.5 |  |
| deltablue | deltablue.lua:287 | 4.2 | 100 | 0/20/0/0/40/0/20/0/0/20/0/0 | 20 | (tab) -> tab | from loop 55%; SELF 100%; varying closure | 10 | 642400 | 5.0 | leaf |
| deltablue | deltablue.lua:496 | 4.1 | 50 | 4/17/0/0/19/7/0/4/31/7/0/11 | 21 | (tab,tab,tab) -> - | from loop 100%; SELF 100%; same closure | 19 | 224180 | 14.0 |  |
| deltablue | deltablue.lua:106 | 3.4 | 100 | 0/13/18/0/37/0/4/0/24/4/0/0 | 31 | (tab,int) -> tab|nil | from loop 40%; SELF 100%; same closure | 40 | 112860 | 22.7 |  |
| deltablue | deltablue.lua:351 | 3.1 | 100 | 0/14/0/0/59/0/5/0/17/5/0/0 | 14 | (tab) -> - | from loop 100%; SELF 100%; from C/meta 66880; same closure | 25 | 111320 | 20.8 |  |
| deltablue | deltablue.lua:275 | 2.5 | 100 | 0/20/20/0/20/0/20/0/0/20/0/0 | 40 | (tab) -> bool | from loop 58%; SELF 100%; from C/meta 107580; varying closure | 8 | 377080 | 5.0 | leaf |
| deltablue | deltablue.lua:472 | 2.4 | 0 | 2/15/5/2/22/7/0/2/34/0/0/10 | 24 | (tab,tab) -> tab | SELF 100%; same closure | 58 | 880 | 2106.5 |  |
| deltablue | deltablue.lua:283 | 2.2 | 100 | 0/20/0/0/40/0/20/0/0/20/0/0 | 20 | (tab) -> tab | SELF 100%; same closure | 10 | 332200 | 5.0 | leaf |
| deltablue | deltablue.lua:432 | 2.2 | 0 | 0/12/25/4/29/4/0/0/21/0/0/4 | 42 | (tab,tab) -> tab | SELF 100%; same closure | 34 | 1100 | 1481.6 |  |
| deltablue | deltablue.lua:240 | 2.1 | 100 | 0/21/0/6/46/0/14/0/8/6/0/0 | 26 | (tab,int) -> - | SELF 100%; varying closure | 68 | 88440 | 18.0 |  |
| deltablue | deltablue.lua:51 | 1.5 | 100 | 0/20/20/0/40/0/0/0/0/20/0/0 | 40 | (tab,tab) -> bool | upval 100%; same closure | 8 | 221320 | 5.0 | leaf |
| deltablue | deltablue.lua:53 | 1.4 | 100 | 0/17/33/0/0/0/17/0/17/17/0/0 | 50 | (tab,tab) -> tab | upval 100%; same closure | 10 | 177320 | 6.0 |  |
| deltablue | deltablue.lua:547 | 1.4 | 1 | 19/4/28/6/6/9/4/8/9/0/4/2 | 57 | (int) -> flt | from loop 100%; local 100%; same closure | 127 | 220 | 4731.0 |  |
| deltablue | deltablue.lua:291 | 1.3 | 100 | 0/7/0/0/57/0/7/0/24/7/0/0 | 7 | (tab) -> - | from loop 100%; SELF 100%; varying closure | 17 | 66000 | 15.3 |  |
| deltablue | deltablue.lua:70 | 1.2 | 100 | 0/0/0/0/50/7/14/0/7/0/14/7 | 0 | (str,int) -> - | from loop 99%; global 100%; same closure | 20 | 66660 | 14.0 |  |
| deltablue | deltablue.lua:82 | 1.0 | 100 | 20/0/0/0/20/0/0/20/0/20/0/20 | 20 | (tab,tab) -> - | SELF 100%; same closure | 6 | 155320 | 5.0 | leaf |
| eventsim | eventsim.lua:46 | 36.1 | 8 | 13/22/10/5/2/0/10/27/10/1/0/0 | 50 | (tab) -> tab|nil | from loop 100%; SELF 100%; same closure | 49 | 299378 | 157.8 |  |
| eventsim | eventsim.lua:21 | 32.2 | 100 | 0/25/12/0/50/0/0/0/0/12/0/0 | 38 | (tab,tab) -> bool | from loop 100%; upval 100%; same closure | 19 | 5261943 | 8.0 | leaf |
| eventsim | eventsim.lua:28 | 7.1 | 36 | 12/11/8/2/28/6/6/13/11/3/0/0 | 33 | (tab,tab) -> - | SELF 100%; same closure | 33 | 299377 | 30.8 |  |
| eventsim | eventsim.lua:190 | 4.3 | 0 | 5/11/0/5/32/26/5/5/11/0/0/0 | 21 | () -> - | local 100%; same closure | 28 | 1 | 5688169.0 |  |
| eventsim | eventsim.lua:150 | 4.0 | 100 | 10/11/10/1/34/3/9/2/15/3/3/0 | 32 | (tab) -> - | from loop 100%; local 100%; varying closure | 62 | 150100 | 34.7 |  |
| eventsim | eventsim.lua:93 | 2.5 | 100 | 9/0/0/0/45/18/0/0/9/9/9/0 | 9 | (flt,str,tab,tab|nil) -> - | from loop 0%; upval 100%; local 0%; same closure | 13 | 299377 | 11.0 |  |
| eventsim | eventsim.lua:79 | 2.4 | 100 | 43/0/0/0/0/0/43/0/0/14/0/0 | 43 | () -> flt | from loop 0%; upval 100%; local 0%; same closure | 11 | 448843 | 7.0 | leaf |
| eventsim | eventsim.lua:84 | 2.3 | 100 | 30/0/10/0/10/10/10/0/20/10/0/0 | 40 | (flt) -> flt | upval 100%; same closure | 13 | 298643 | 10.0 |  |
| eventsim | eventsim.lua:128 | 2.3 | 100 | 15/5/15/0/35/5/10/0/10/5/0/0 | 35 | (tab,tab) -> - | from loop 62%; SELF 100%; same closure | 25 | 148643 | 20.0 |  |
| eventsim | eventsim.lua:138 | 2.1 | 5 | 3/20/3/3/46/0/0/7/12/5/0/0 | 30 | (tab) -> - | SELF 100%; same closure | 27 | 148960 | 18.6 |  |
| eventsim | eventsim.lua:119 | 2.0 | 100 | 40/0/0/0/40/0/0/0/0/20/0/0 | 40 | (tab) -> int | from loop 28%; SELF 100%; same closure | 8 | 524487 | 5.0 | leaf |
| eventsim | eventsim.lua:123 | 1.7 | 100 | 25/0/0/0/42/17/0/0/8/8/0/0 | 25 | (tab) -> - | from loop 50%; SELF 100%; same closure | 15 | 185474 | 12.0 |  |
| eventsim | eventsim.lua:170 | 1.0 | 100 | 22/0/0/0/56/0/0/0/11/11/0/0 | 22 | (tab,tab) -> - | from C/meta 148643 | 11 | 148643 | 9.0 |  |
| funcs | funcs.lua:47 | 25.4 | 37 | 0/0/26/8/8/0/24/5/21/0/0/8 | 34 | () -> - | local 100%; from C/meta 480000; same closure | 28 | 480001 | 38.0 |  |
| funcs | funcs.lua:14 | 21.3 | 100 | 0/0/10/0/10/0/10/0/10/10/20/30 | 10 | () -> tab | from loop 63%; upval 100%; local 0%; same closure | 12 | 1528806 | 10.0 |  |
| funcs | funcs.lua:87 | 9.0 | 100 | 11/11/0/0/0/0/67/0/0/11/0/0 | 22 | () -> int | from C/meta 715200 | 12 | 715200 | 9.0 | leaf |
| funcs | funcs.lua:0 | 8.5 | 0 | 46/0/12/0/0/0/0/13/21/0/0/9 | 58 | () -> - |  | 323 | 1 | 6079336.0 |  |
| funcs | funcs.lua:18 | 6.4 | 18 | 11/11/20/13/0/0/13/0/13/2/0/15 | 57 | () -> int | from loop 100%; local 100%; from C/meta 81600; same closure | 21 | 84001 | 55.0 |  |
| funcs | funcs.lua:64 | 4.7 | 0 | 7/14/14/14/0/0/0/28/14/0/0/7 | 50 | (fun,tab) -> tab | from loop 100%; local 100%; same closure | 19 | 2400 | 1398.0 |  |
| funcs | funcs.lua:37 | 4.4 | 62 | 10/0/13/10/5/13/13/15/10/0/5/5 | 33 | () -> - | from loop 100%; local 100%; varying closure | 34 | 81601 | 39.0 |  |
| funcs | funcs.lua:58 | 3.5 | 2 | 0/0/20/20/0/0/0/39/20/0/0/0 | 40 | (fun,tab) -> tab | from loop 31%; upval 69%; local 31%; same closure | 13 | 7793 | 320.9 |  |
| funcs | funcs.lua:78 | 2.7 | 100 | 0/0/25/0/0/0/50/0/25/0/0/0 | 25 | (int) -> - | from C/meta 480000 | 6 | 480000 | 4.0 |  |
| funcs | funcs.lua:189 | 2.7 | 100 | 25/25/25/0/0/0/0/0/0/25/0/0 | 75 | (int) -> bool | from loop 100%; local 100%; varying closure | 8 | 480000 | 4.0 | leaf |
| funcs | funcs.lua:94 | 2.0 | 100 | 17/17/33/0/0/0/0/17/0/17/0/0 | 67 | (tab,int) -> int | from C/meta 242403 | 9 | 242403 | 6.0 | leaf |
| funcs | funcs.lua:72 | 2.0 | 1 | 0/0/50/17/0/0/0/17/17/0/0/0 | 67 | (fun,int,tab) -> int | from loop 100%; local 100%; same closure | 12 | 2400 | 593.0 |  |
| funcs | funcs.lua:130 | 1.9 | 100 | 0/13/33/0/2/13/13/0/13/11/0/1 | 46 | (int) -> str | from loop 100%; local 100%; same closure | 22 | 146401 | 9.1 |  |
| funcs | funcs.lua:121 | 1.5 | 100 | 37/26/4/0/4/5/3/0/6/11/3/0 | 68 | (int) -> int | from C/meta 146401 | 31 | 146401 | 7.1 |  |
| funcs | funcs.lua:180 | 1.3 | 100 | 50/0/0/0/0/0/0/0/0/50/0/0 | 50 | (int) -> int | from C/meta 480000 | 4 | 480000 | 2.0 | leaf |
| funcs | funcs.lua:178 | 1.3 | 100 | 50/0/0/0/0/0/0/0/0/50/0/0 | 50 | (int,int) -> int | upval 100%; same closure | 4 | 480000 | 2.0 | leaf |
| havlak | havlak.lua:177 | 57.1 | 1 | 3/12/9/5/15/3/4/20/14/0/5/9 | 29 | (tab,tab) -> - | from loop 100%; local 100%; same closure | 269 | 5628 | 4868.3 |  |
| havlak | havlak.lua:200 | 12.4 | 58 | 3/5/17/0/7/3/24/15/19/3/0/3 | 25 | (tab,int) -> int | self-rec 97%; upval 97%; local 3%; varying closure | 31 | 202860 | 29.3 |  |
| havlak | havlak.lua:152 | 6.4 | 67 | 0/13/29/11/18/0/0/0/0/10/10/10 | 53 | (tab) -> tab | from loop 100%; SELF 100%; same closure | 27 | 296072 | 10.5 | leaf |
| havlak | havlak.lua:196 | 5.4 | 100 | 0/33/21/0/0/0/13/13/0/21/0/0 | 54 | (int,int) -> bool | from loop 100%; local 100%; varying closure | 10 | 538384 | 4.8 | leaf |
| havlak | havlak.lua:140 | 3.4 | 100 | 0/0/0/0/50/12/12/0/12/0/12/0 | 0 | () -> - | from loop 100%; global 100%; same closure | 11 | 202860 | 8.0 |  |
| havlak | havlak.lua:59 | 2.9 | 100 | 4/5/0/0/50/5/5/4/5/5/14/4 | 9 | (tab|nil,bool) -> tab | global 100%; same closure | 28 | 65016 | 21.6 |  |
| havlak | havlak.lua:144 | 2.1 | 100 | 0/0/0/0/80/0/0/0/0/20/0/0 | 0 | (tab,tab,int) -> - | SELF 100%; same closure | 5 | 202860 | 5.0 | leaf |
| havlak | havlak.lua:106 | 1.9 | 100 | 13/0/13/0/40/7/0/7/7/7/0/7 | 27 | (tab,tab,bool) -> tab | from loop 100%; SELF 100%; same closure | 18 | 59388 | 15.0 |  |
| havlak | havlak.lua:114 | 1.8 | 35 | 10/0/5/0/30/10/5/0/30/5/0/5 | 15 | (tab,int) -> - | self-rec 100%; upval 100%; same closure | 23 | 42616 | 20.0 |  |
| havlak | havlak.lua:77 | 1.7 | 100 | 17/0/0/0/33/0/0/17/0/17/0/17 | 17 | (tab,tab) -> - | from loop 100%; SELF 100%; same closure | 7 | 137872 | 6.0 | leaf |
| lcs | lcs.lua:86 | 58.3 | 0 | 27/7/16/6/5/0/5/22/11/0/0/0 | 56 | (str,str) -> int | from loop 91%; local 100%; same closure | 68 | 35 | 2001600.9 |  |
| lcs | lcs.lua:48 | 41.1 | 0 | 10/14/10/18/8/0/0/29/8/0/0/3 | 52 | (str,str) -> int | from loop 97%; local 100%; same closure | 123 | 33 | 1494687.3 |  |
| listrec | listrec.lua:38 | 66.6 | 9 | 0/38/8/17/34/0/0/0/0/3/0/0 | 63 | (tab,tab) -> bool | upval 100%; same closure | 14 | 2528100 | 37.4 | leaf |
| listrec | listrec.lua:51 | 17.8 | 100 | 0/10/35/0/7/0/20/0/20/8/0/0 | 45 | (tab,tab,tab) -> tab | self-rec 100%; from loop 0%; upval 100%; local 0%; same closure | 26 | 2528100 | 10.0 |  |
| listrec | listrec.lua:22 | 4.6 | 100 | 17/17/0/0/17/0/17/0/17/17/0/0 | 33 | (tab|nil) -> int | self-rec 100%; from loop 0%; upval 100%; local 0%; same closure | 11 | 1091700 | 6.0 |  |
| listrec | listrec.lua:10 | 3.1 | 100 | 0/0/0/0/50/0/0/0/0/25/25/0 | 0 | (int,tab|nil) -> tab | from loop 24%; upval 100%; same closure | 6 | 1107900 | 4.0 | leaf |
| listrec | listrec.lua:15 | 2.8 | 100 | 14/14/14/0/0/0/28/0/28/0/0/0 | 43 | (int) -> nil | self-rec 99%; from loop 1%; upval 99%; local 1%; same closure | 13 | 572400 | 7.0 |  |
| listrec | listrec.lua:29 | 1.9 | 0 | 20/20/0/20/40/0/0/0/0/0/0/0 | 60 | (tab) -> int | from loop 100%; local 100%; same closure | 10 | 1800 | 1528.0 | leaf |
| listrec | listrec.lua:60 | 1.5 | 0 | 0/13/25/12/25/0/12/0/12/0/0/0 | 50 | (tab) -> tab | from loop 100%; local 100%; same closure | 12 | 900 | 2403.0 |  |
| listrec | listrec.lua:69 | 1.5 | 100 | 0/13/12/0/25/0/25/0/25/0/0/0 | 25 | (tab|nil,tab) -> tab | self-rec 100%; from loop 0%; upval 100%; local 0%; same closure | 12 | 270900 | 8.0 |  |
| lzw | lzw.lua:41 | 56.4 | 0 | 3/9/37/15/7/0/2/12/7/0/7/2 | 63 | (str) -> tab | from loop 99%; local 100%; same closure | 48 | 101 | 408302.6 |  |
| lzw | lzw.lua:67 | 16.1 | 0 | 11/16/21/5/5/0/5/21/5/0/5/5 | 53 | (tab) -> - | from loop 99%; local 100%; same closure | 67 | 101 | 116399.1 |  |
| lzw | lzw.lua:20 | 14.8 | 0 | 17/6/6/6/0/0/22/17/11/0/0/17 | 34 | (int) -> - | from loop 100%; local 100%; same closure | 39 | 100 | 108510.3 |  |
| lzw | lzw.lua:11 | 11.5 | 100 | 43/0/0/0/0/0/43/0/0/14/0/0 | 43 | (int) -> int | from loop 100%; upval 100%; same closure | 11 | 1200000 | 7.0 | leaf |
| matmul | matmul.lua:53 | 75.9 | 0 | 40/0/0/20/0/0/0/40/0/0/0/0 | 60 | (tab,tab) -> tab | from loop 75%; local 100%; same closure | 36 | 4 | 46659490.0 | leaf |
| matmul | matmul.lua:34 | 22.7 | 0 | 33/0/0/17/0/0/0/50/0/0/0/0 | 50 | (tab,tab) -> tab | local 100%; same closure | 36 | 2 | 27938246.0 | leaf |
| minivm | minivm.lua:80 | 36.5 | 0 | 19/32/0/5/0/0/27/17/0/0/0/0 | 56 | (tab,int) -> int | from loop 100%; local 100%; same closure | 271 | 3 | 20976588.0 |  |
| minivm | minivm.lua:244 | 20.9 | 0 | 8/17/17/8/17/0/8/17/8/0/0/0 | 50 | (tab) -> int | from loop 100%; SELF 100%; same closure | 28 | 3 | 12011025.0 |  |
| minivm | minivm.lua:180 | 8.8 | 100 | 14/0/0/0/57/0/0/14/0/14/0/0 | 14 | (tab,int) -> - | SELF 100%; same closure | 8 | 2171076 | 7.0 | leaf |
| minivm | minivm.lua:185 | 8.8 | 100 | 14/0/0/0/57/0/0/14/0/14/0/0 | 14 | (tab) -> int | from loop 1%; SELF 100%; same closure | 9 | 2171073 | 7.0 | leaf |
| minivm | minivm.lua:196 | 6.3 | 100 | 7/0/14/0/36/0/7/0/29/7/0/0 | 21 | (tab) -> - | from C/meta 772899 | 15 | 772899 | 14.0 |  |
| minivm | minivm.lua:206 | 6.2 | 100 | 9/0/9/0/45/0/0/9/18/9/0/0 | 18 | (tab) -> - | from C/meta 967371 | 12 | 967371 | 11.0 |  |
| minivm | minivm.lua:191 | 4.9 | 100 | 20/0/0/0/40/0/0/20/0/20/0/0 | 20 | (tab,int) -> int | SELF 100%; same closure | 7 | 1690929 | 5.0 | leaf |
| minivm | minivm.lua:207 | 1.4 | 100 | 9/0/9/0/45/0/0/9/18/9/0/0 | 18 | (tab) -> - | from C/meta 214821 | 12 | 214821 | 11.0 |  |
| minivm | minivm.lua:205 | 1.3 | 100 | 11/0/11/0/44/0/0/0/22/11/0/0 | 22 | (tab) -> - | from loop 100%; local 100%; varying closure | 10 | 251979 | 9.0 |  |
| queens | queens.lua:19 | 100.0 | 6 | 25/13/5/9/0/0/29/18/1/1/0/0 | 52 | (int) -> - | self-rec 100%; upval 100%; local 0%; varying closure | 71 | 1870640 | 117.9 |  |
| raytrace | raytrace.lua:29 | 26.2 | 100 | 42/0/0/0/50/0/0/0/0/8/0/0 | 42 | (tab,tab) -> num | SELF 100%; same closure | 18 | 1875638 | 12.0 | leaf |
| raytrace | raytrace.lua:42 | 14.6 | 100 | 33/6/17/0/26/0/1/0/11/5/0/0 | 57 | (tab,tab,tab) -> flt|nil | SELF 100%; from C/meta 655164; same closure | 43 | 655165 | 19.1 |  |
| raytrace | raytrace.lua:14 | 12.4 | 100 | 0/0/0/0/43/14/14/0/14/0/14/0 | 0 | (num,num,num) -> - | from loop 4%; upval 96%; local 4%; same closure | 10 | 1526601 | 7.0 |  |
| raytrace | raytrace.lua:19 | 12.1 | 100 | 27/0/0/0/55/0/9/0/9/0/0/0 | 27 | (tab,tab) -> - | from C/meta 948461 | 16 | 948461 | 11.0 |  |
| raytrace | raytrace.lua:101 | 10.1 | 21 | 0/10/31/11/11/2/11/9/9/2/0/2 | 53 | (tab,tab) -> tab|nil | upval 100%; same closure | 26 | 163791 | 52.8 |  |
| raytrace | raytrace.lua:21 | 7.7 | 100 | 19/12/12/0/19/12/6/0/19/0/0/0 | 44 | (tab,num) -> - | from C/meta 414329 | 51 | 414329 | 16.0 |  |
| raytrace | raytrace.lua:113 | 4.9 | 100 | 34/7/23/0/11/1/10/0/13/3/0/0 | 63 | (tab,tab,int) -> tab | self-rec 45%; from loop 55%; upval 45%; local 55%; same closure | 89 | 107018 | 39.6 |  |
| raytrace | raytrace.lua:68 | 4.0 | 100 | 14/10/23/0/29/5/0/0/14/5/0/0 | 47 | (tab,tab,tab) -> flt|nil | from loop 100%; SELF 100%; varying closure | 28 | 163791 | 20.8 |  |
| raytrace | raytrace.lua:0 | 3.8 | 0 | 46/2/27/2/7/0/0/0/16/0/0/0 | 76 | () -> - |  | 315 | 1 | 3246318.0 |  |
| raytrace | raytrace.lua:18 | 1.3 | 100 | 27/0/0/0/55/0/9/0/9/0/0/0 | 27 | (tab,tab) -> - | from C/meta 104992 | 16 | 104992 | 11.0 |  |
| rbtree | rbtree.lua:18 | 41.5 | 4 | 0/47/1/16/36/0/0/0/0/1/0/0 | 63 | (tab,int) -> tab|nil | SELF 100%; same closure | 18 | 600000 | 80.6 | leaf |
| rbtree | rbtree.lua:75 | 26.5 | 15 | 1/30/13/11/43/0/0/0/0/1/1/0 | 55 | (tab,int,int) -> bool | from loop 100%; SELF 100%; same closure | 108 | 240000 | 128.9 |  |
| rbtree | rbtree.lua:258 | 8.8 | 100 | 3/31/12/0/29/0/12/0/6/6/0/0 | 46 | (tab,int|nil,int|nil) -> int | self-rec 100%; upval 100%; local 0%; varying closure | 58 | 623440 | 16.5 |  |
| rbtree | rbtree.lua:0 | 5.3 | 0 | 21/10/15/10/13/0/0/10/21/0/0/0 | 56 | () -> - |  | 151 | 1 | 6233221.0 |  |
| rbtree | rbtree.lua:204 | 3.3 | 100 | 3/12/21/2/49/0/0/0/10/3/0/0 | 38 | (tab,int) -> bool | from loop 100%; SELF 100%; same closure | 70 | 120000 | 32.2 |  |
| rbtree | rbtree.lua:281 | 2.9 | 100 | 43/0/0/0/0/0/43/0/0/14/0/0 | 43 | (int) -> int | from loop 100%; local 100%; same closure | 11 | 480000 | 7.0 | leaf |
| rbtree | rbtree.lua:33 | 2.3 | 100 | 0/0/18/0/27/0/0/0/18/18/0/18 | 18 | (tab,int) -> int|nil | from loop 100%; SELF 100%; same closure | 8 | 480000 | 5.5 |  |
| rbtree | rbtree.lua:155 | 1.7 | 8 | 0/26/6/3/58/0/0/0/2/4/0/0 | 35 | (tab,tab) -> - | SELF 100%; same closure | 102 | 79426 | 25.6 |  |
| rbtree | rbtree.lua:38 | 1.5 | 100 | 0/15/0/3/77/0/0/0/0/5/0/0 | 18 | (tab,tab) -> - | from loop 100%; SELF 100%; same closure | 29 | 85663 | 20.3 | leaf |
| rbtree | rbtree.lua:137 | 1.5 | 100 | 0/17/0/5/69/0/0/0/0/9/0/0 | 23 | (tab,tab,tab) -> - | SELF 100%; same closure | 18 | 148371 | 11.6 | leaf |
| rbtree | rbtree.lua:56 | 1.5 | 100 | 0/15/0/3/77/0/0/0/0/5/0/0 | 18 | (tab,tab) -> - | from loop 100%; SELF 100%; same closure | 29 | 83641 | 20.3 | leaf |
| rbtree | rbtree.lua:244 | 1.4 | 100 | 0/13/0/0/25/0/31/0/19/13/0/0 | 13 | (tab) -> - | self-rec 100%; upval 100%; local 0%; varying closure | 14 | 199030 | 8.0 |  |
| rbtree | rbtree.lua:315 | 1.4 | 100 | 44/6/0/0/0/0/44/0/0/6/0/0 | 50 | (int,int) -> - | upval 100%; varying closure | 27 | 99509 | 16.0 |  |
| template | template.lua:72 | 45.4 | 2 | 6/11/16/14/10/6/3/13/11/0/0/8 | 47 | (tab,tab,tab) -> tab | self-rec 87%; upval 100%; same closure | 83 | 84230 | 208.2 |  |
| template | template.lua:60 | 31.8 | 14 | 0/12/19/6/6/6/0/12/25/4/0/10 | 38 | (tab,str) -> int|flt|tab|str | from loop 100%; upval 100%; same closure | 28 | 443542 | 27.7 |  |
| template | template.lua:0 | 8.2 | 0 | 42/0/15/14/14/0/0/0/14/0/0/1 | 71 | () -> - |  | 144 | 1 | 3157057.0 |  |
| template | template.lua:131 | 5.9 | 19 | 21/1/9/4/17/0/20/7/12/0/5/4 | 35 | (int) -> tab | from loop 100%; local 100%; same closure | 82 | 11200 | 202.3 |  |
| template | template.lua:122 | 4.8 | 100 | 43/0/0/0/0/0/43/0/0/14/0/0 | 43 | (int) -> int | from loop 83%; upval 100%; same closure | 11 | 263881 | 7.0 | leaf |
| template | template.lua:14 | 1.6 | 100 | 0/0/50/0/0/0/25/0/25/0/0/0 | 50 | (flt) -> - | from C/meta 157254 | 6 | 157254 | 4.0 |  |
| towers | towers.lua:46 | 31.0 | 100 | 15/8/35/4/15/0/0/0/15/8/0/0 | 62 | (tab,int,int,int) -> - | self-rec 100%; from loop 0%; SELF 100%; same closure | 29 | 3047304 | 13.0 |  |
| towers | towers.lua:35 | 23.8 | 100 | 10/0/20/0/40/0/0/0/20/10/0/0 | 30 | (tab,int,int) -> - | SELF 100%; same closure | 11 | 3047304 | 10.0 |  |
| towers | towers.lua:16 | 23.7 | 100 | 0/20/0/0/50/0/0/20/0/10/0/0 | 20 | (tab,tab,int) -> - | from loop 0%; SELF 100%; same closure | 15 | 3048984 | 10.0 |  |
| towers | towers.lua:25 | 21.5 | 100 | 0/22/0/0/44/0/0/22/0/11/0/0 | 22 | (tab,int) -> tab | SELF 100%; same closure | 16 | 3047304 | 9.0 |  |
| wordfreq | wordfreq.lua:39 | 37.0 | 0 | 18/11/10/4/4/3/17/9/15/0/0/9 | 43 | (int) -> - | from loop 100%; local 100%; same closure | 87 | 140 | 197680.4 |  |
| wordfreq | wordfreq.lua:9 | 28.9 | 100 | 43/0/0/0/0/0/43/0/0/14/0/0 | 43 | (int) -> int | from loop 100%; upval 100%; same closure | 11 | 3091525 | 7.0 | leaf |
| wordfreq | wordfreq.lua:77 | 21.8 | 100 | 0/25/12/0/0/0/25/25/0/12/0/0 | 38 | (str,str) -> bool | from C/meta 2041407 | 17 | 2041407 | 8.0 | leaf |
| wordfreq | wordfreq.lua:62 | 9.2 | 0 | 24/12/3/0/12/0/0/24/24/0/0/0 | 39 | (str,tab) -> int | from loop 100%; local 100%; same closure | 21 | 140 | 49353.8 |  |
| wordfreq | wordfreq.lua:0 | 1.8 | 0 | 15/14/0/14/0/0/0/56/0/0/0/0 | 43 | () -> - |  | 133 | 1 | 1346952.0 |  |
| wordfreq | wordfreq.lua:72 | 1.0 | 0 | 25/0/0/0/0/0/0/25/25/0/0/25 | 25 | (tab) -> tab | from loop 100%; local 100%; same closure | 20 | 140 | 5399.1 |  |

## Loops with >= 0.5% of a program's bytecodes

depth: nesting (0 = outermost), i = innermost. status: compiled / rejected (reason@line) / given-up / nc (not a candidate: blocking classes). blocking opcodes with static counts. iters = executions of the head; iters/entry = head executions per execution of the instruction before the head; body% includes inner loops, own% only the bytecodes attributed to this loop.

| program | head | kind | depth | len | status | blocking opcodes | iters | iters/entry | body% | own% |
|:--|:--|:--|:--|--:|:--|:--|--:|--:|--:|--:|
| closures | closures.lua:52 | for | 0i | 6 | nc: call:lua | CALLx1 | 3450000 | 3.0 | 14.1 | 14.1 |
| closures | closures.lua:29 | for | 0i | 5 | nc: call:leaf | CALLx1 | 2300000 | 10000.0 | 7.8 | 7.8 |
| closures | closures.lua:44 | for | 0i | 6 | nc: call:leaf | CALLx1 | 1729600 | 7520.0 | 7.1 | 7.1 |
| closures | closures.lua:36 | for | 0i | 11 | nc: call:leaf,other:len | CALLx1 LENx1 | 1150000 | 10000.0 | 5.9 | 5.9 |
| closures | closures.lua:107 | for | 0i | 18 | nc: call:leaf | CALLx4 | 575000 | 5000.0 | 5.5 | 5.5 |
| closures | closures.lua:101 | for | 0i | 10 | nc: call:leaf | CALLx1 | 1150000 | 10000.0 | 5.5 | 5.5 |
| closures | closures.lua:60 | for | 0i | 7 | nc: call:C,global,other:misc | CALLx1 GETTABUPx1 VARARGx1 | 1150000 | 4.0 | 4.7 | 4.7 |
| closures | closures.lua:74 | for | 0i | 6 | nc: call:leaf | CALLx1 | 1150000 | 10000.0 | 3.9 | 3.9 |
| closures | closures.lua:91 | for | 0i | 19 | nc: call:lua | CALLx1 | 287500 | 2500.0 | 2.4 | 2.4 |
| fannkuch | fannkuch.lua:24 | while | 4i | 11 | compiled entries 5734509 regs 4 int + 0 flt |  | 19344324 | 3.4 | 54.7 | 54.7 |
| fannkuch | fannkuch.lua:21 | while | 3 | 19 | nc: inner | JMPx1 | 6823155 | 6.3 | 71.6 | 16.9 |
| fannkuch | fannkuch.lua:17 | for | 3i | 3 | compiled entries 1088641 regs 3 int + 0 flt deopt m0/a0/t8/y0 |  | 9797760 | 9.0 | 14.0 | 14.0 |
| fannkuch | fannkuch.lua:16 | while | 2 | 43 | nc: inner | FORLOOPx1 FORPREPx1 JMPx2 | 1088640 | 2.0 | 92.4 | 6.7 |
| fannkuch | fannkuch.lua:46 | for | 2 | 30 | nc: inner,other:bool | FORLOOPx1 FORPREPx1 LOADFALSEx1 | 781947 | 1.4 | 4.8 | 3.3 |
| fannkuch | fannkuch.lua:16 | repeat | 1 | 85 | nc: inner,other:bool,repeat | FORLOOPx3 FORPREPx3 JMPx3 LOADFALSEx1 LOADTRUEx1 | 1088640 | 362880.0 | 100.0 | 2.9 |
| fannkuch | fannkuch.lua:59 | for | 3i | 5 | compiled entries 237627 regs 3 int + 0 flt |  | 781920 | 3.3 | 1.5 | 1.5 |
| heapsort | heapsort.lua:18 | while | 1i | 28 | rejected (too-many-values) entries 0 regs 7 int + 0 flt |  | 7569012 | 11.2 | 70.5 | 70.5 |
| heapsort | heapsort.lua:52 | while | 4i | 9 | nc: call:leaf | CALLx1 | 796200 | 2.5 | 2.7 | 2.7 |
| heapsort | heapsort.lua:53 | while | 4i | 9 | nc: call:leaf | CALLx1 | 762608 | 2.4 | 2.5 | 2.5 |
| heapsort | heapsort.lua:37 | for | 0i | 10 | nc: call:lua | CALLx1 | 449997 | 149999.0 | 2.2 | 2.2 |
| heapsort | heapsort.lua:82 | for | 0i | 18 | nc: alloc,call:cold,call:leaf,field,global | CALLx3 CONCATx1 GETFIELDx1 GETTABUPx2 | 562494 | 93749.0 | 2.1 | 2.1 |
| heapsort | heapsort.lua:72 | while | 1i | 15 | nc: call:leaf | CALLx1 | 395797 | 3.9 | 2.0 | 2.0 |
| heapsort | heapsort.lua:94 | for | 1i | 6 | nc: call:leaf | CALLx1 | 450000 | 150000.0 | 1.2 | 1.2 |
| heapsort | heapsort.lua:51 | while | 2 | 31 | nc: call:leaf,inner | CALLx2 JMPx3 | 326595 | 17.8 | 6.7 | 1.2 |
| heapsort | heapsort.lua:34 | for | 0i | 5 | nc: call:lua | CALLx1 | 225000 | 75000.0 | 0.6 | 0.6 |
| json | json.lua:101 | while | 3i | 24 | nc: call:C,call:string,other:len,other:return | CALLx3 LENx1 RETURNx1 | 1479445 | 1.0 | 16.6 | 16.6 |
| json | json.lua:151 | while | 0i | 75 | nc: call:cold,call:lua,call:string,global,other:len,other:misc,other:return | CALLx12 GETTABUPx3 LENx1 LOADNILx2 RETURNx1 | 148111 | 5.0 | 12.9 | 12.9 |
| json | json.lua:45 | for | 0i | 20 | nc: call:lua,other:len | CALLx2 LENx2 | 296222 | 5.0 | 7.8 | 7.8 |
| json | json.lua:101 | while | 2 | 79 | nc: call:C,call:cold,call:string,global,inner,other:len,other:return | CALLx8 GETTABUPx1 JMPx1 LENx4 RETURNx1 | 1479445 | 1.1 | 21.4 | 4.8 |
| json | json.lua:101 | while | 0 | 88 | nc: call:C,call:cold,call:string,global,inner,other:len,other:return | CALLx9 GETTABUPx2 JMPx3 LENx4 RETURNx1 | 1479445 | 5.0 | 27.1 | 3.8 |
| json | json.lua:134 | while | 0i | 38 | nc: call:cold,call:lua,call:string,global,other:len,other:misc,other:return | CALLx5 GETTABUPx1 LENx1 LOADNILx1 RETURNx1 | 59533 | 4.0 | 2.5 | 2.5 |
| json | json.lua:234 | gfor | 0i | 12 | nc: call:lua,gfor,other:len | CALLx1 LENx1 TFORCALLx1 | 148111 | 5.0 | 1.9 | 1.9 |
| json | json.lua:101 | while | 1 | 85 | nc: call:C,call:cold,call:string,global,inner,other:len,other:return | CALLx9 GETTABUPx2 JMPx2 LENx4 RETURNx1 | 1479445 | 1.0 | 23.3 | 1.9 |
| json | json.lua:55 | for | 0i | 11 | nc: call:lua,other:len | CALLx1 LENx1 | 119066 | 4.0 | 1.6 | 1.6 |
| mandelbrot | mandelbrot.lua:16 | while | 2i | 23 | compiled entries 462383 regs 2 int + 7 flt |  | 20784979 | 45.0 | 98.1 | 98.1 |
| mandelbrot | mandelbrot.lua:12 | for | 1 | 39 | nc: inner | JMPx1 | 462400 | 680.0 | 100.0 | 1.9 |
| nbody | nbody.lua:61 | for | 1i | 63 | nc: call:math,field | CALLx1 GETFIELDx7 SETFIELDx3 | 3500000 | 2.0 | 74.1 | 74.1 |
| nbody | nbody.lua:57 | for | 0 | 95 | nc: call:math,field,inner | CALLx1 FORLOOPx1 FORPREPx1 GETFIELDx14 SETFIELDx9 | 1750000 | 5.0 | 97.9 | 23.8 |
| nbody | nbody.lua:120 | for | 0i | 6 | nc: call:lua | CALLx1 | 350000 | 350000.0 | 1.1 | 1.1 |
| richards | richards.lua:232 | while | 1i | 11 | nc: call:leaf,field,self | CALLx1 GETFIELDx3 SELFx1 SETFIELDx1 | 2132100 | 1.6 | 15.2 | 15.2 |
| richards | richards.lua:232 | while | 0 | 17 | nc: call:leaf,call:lua,field,inner,self | CALLx2 GETFIELDx4 JMPx1 SELFx2 SETFIELDx3 | 2132100 | 2.6 | 23.1 | 7.9 |
| richards | richards.lua:29 | for | 0i | 14 | compiled entries 99824 regs 5 int + 0 flt |  | 399360 | 4.0 | 2.9 | 2.9 |
| richards | richards.lua:158 | for | 0i | 9 | nc: field | GETFIELDx1 SETFIELDx1 | 186160 | 4.0 | 1.1 | 1.1 |
| sieve | sieve.lua:15 | for | 1i | 2 | compiled entries 3778 regs 2 int + 0 flt |  | 38264483 | 10085.5 | 45.5 | 45.5 |
| sieve | sieve.lua:22 | for | 0i | 6 | compiled entries 118 regs 3 int + 0 flt |  | 18050382 | 152969.3 | 33.0 | 33.0 |
| sieve | sieve.lua:9 | for | 0i | 2 | given-up entries 67 regs 2 int + 0 flt deopt m0/a0/t64/y0 |  | 18050500 | 152970.3 | 21.4 | 21.4 |
| spectralnorm | spectralnorm.lua:14 | for | 1i | 10 | nc: call:leaf | CALLx1 | 10368000 | 720.0 | 23.5 | 23.5 |
| spectralnorm | spectralnorm.lua:24 | for | 1i | 10 | nc: call:leaf | CALLx1 | 10368000 | 720.0 | 23.5 | 23.5 |
| strings | strings.lua:64 | for | 0i | 25 | nc: call:string,field,global | CALLx2 GETFIELDx2 GETTABUPx2 | 2655826 | 13279.1 | 75.8 | 75.8 |
| strings | strings.lua:24 | for | 0i | 28 | nc: alloc,call:leaf,other:len | CALLx1 CONCATx2 LENx2 | 400000 | 2000.0 | 9.6 | 9.6 |
| strings | strings.lua:39 | gfor | 0i | 9 | nc: gfor | TFORCALLx1 | 400000 | 2000.0 | 3.3 | 3.3 |
| strings | strings.lua:78 | while | 0i | 16 | nc: call:string,field,global,other:bool | CALLx1 GETFIELDx1 GETTABUPx1 LOADTRUEx1 | 47140 | 117.8 | 0.9 | 0.9 |
| base64 | base64.lua:24 | while | 0i | 52 | nc: alloc,call:math,call:string,other:len | CALLx4 CONCATx1 LENx1 | 701225 | 415.7 | 36.4 | 36.4 |
| base64 | base64.lua:51 | for | 0i | 83 | nc: call:math,call:string,other:len | CALLx9 LENx3 | 700663 | 415.3 | 33.5 | 33.5 |
| base64 | base64.lua:83 | for | 0i | 13 | nc: call:string,upvalw | CALLx1 SETUPVALx1 | 2100280 | 1250.2 | 29.6 | 29.6 |
| bigint | bigint.lua:63 | for | 1i | 23 | nc: call:math | CALLx1 | 9348538 | 1639.2 | 67.9 | 67.9 |
| bigint | bigint.lua:42 | for | 0i | 16 | nc: call:math | CALLx1 | 4990020 | 1010.7 | 27.2 | 27.2 |
| bigint | bigint.lua:25 | for | 0i | 24 | given-up entries 64 regs 5 int + 0 flt deopt m0/a0/t64/y0 |  | 777824 | 104.4 | 4.4 | 4.4 |
| bounce | bounce.lua:72 | for | 1i | 8 | nc: call:lua,self | CALLx1 SELFx1 | 4200000 | 100.0 | 10.4 | 10.4 |
| coroutines | coroutines.lua:169 | while | 2i | 40 | nc: call:leaf,field,self,upvalw | CALLx1 GETFIELDx5 SELFx1 SETFIELDx2 SETUPVALx2 | 1020700 | 1.0 | 23.4 | 23.4 |
| coroutines | coroutines.lua:34 | gfor | 0i | 10 | nc: call:C,call:leaf,gfor | CALLx2 TFORCALLx1 | 1000000 | 20000.0 | 8.4 | 8.4 |
| coroutines | coroutines.lua:26 | gfor | 0i | 7 | nc: call:C,call:leaf,gfor | CALLx2 TFORCALLx1 | 1000000 | 20000.0 | 7.7 | 7.7 |
| coroutines | coroutines.lua:169 | while | 1 | 45 | nc: call:leaf,field,inner,self,upvalw | CALLx2 GETFIELDx5 JMPx1 SELFx2 SETFIELDx2 SETUPVALx2 | 1020700 | 44.0 | 29.8 | 6.4 |
| coroutines | coroutines.lua:18 | for | 0i | 4 | nc: call:C | CALLx1 | 1000000 | 20000.0 | 5.1 | 5.1 |
| coroutines | coroutines.lua:56 | gfor | 0i | 16 | nc: alloc,call:C,gfor,other:len | CALLx1 EXTRAARGx1 LENx2 NEWTABLEx1 TFORCALLx1 | 500300 | 10006.0 | 4.7 | 4.7 |
| coroutines | coroutines.lua:45 | gfor | 0i | 10 | nc: call:C,gfor | CALLx1 TFORCALLx1 | 500300 | 10006.0 | 4.5 | 4.5 |
| coroutines | coroutines.lua:77 | for | 1i | 8 | compiled entries 31296 regs 4 int + 0 flt |  | 500300 | 16.0 | 3.2 | 3.2 |
| csv | csv.lua:52 | while | 2 | 83 | nc: alloc,call:C,call:cold,call:string,field,global,inner,other:bool,other:len,other:return,self | CALLx9 EXTRAARGx1 GETFIELDx1 GETTABUPx2 JMPx2 LENx4 LOADTRUEx1 NEWTABLEx1 RETURNx1 SELFx7 | 784196 | 1.0 | 47.7 | 41.8 |
| csv | csv.lua:31 | for | 0i | 81 | nc: alloc,call:C,call:leaf,call:lua,call:math,call:string,field,global,other:len | CALLx14 EXTRAARGx1 GETFIELDx6 GETTABUPx6 LENx4 NEWTABLEx1 SETLISTx1 | 112000 | 4000.0 | 19.0 | 19.0 |
| csv | csv.lua:106 | for | 0i | 54 | nc: alloc,call:C,call:string,field,global,self | CALLx4 EXTRAARGx1 GETFIELDx8 GETTABUPx3 NEWTABLEx1 SELFx1 SETFIELDx6 | 112000 | 4000.0 | 10.0 | 10.0 |
| csv | csv.lua:57 | while | 4i | 34 | nc: call:cold,call:string,global,other:bool,other:len,self | CALLx4 GETTABUPx1 LENx2 LOADTRUEx1 SELFx3 | 115146 | 1.8 | 5.6 | 5.6 |
| csv | csv.lua:52 | while | 1 | 88 | nc: alloc,call:C,call:cold,call:string,field,global,inner,other:bool,other:len,other:return,self | CALLx9 EXTRAARGx1 GETFIELDx1 GETTABUPx2 JMPx3 LENx4 LOADTRUEx1 NEWTABLEx1 RETURNx1 SELFx7 | 784196 | 7.0 | 52.5 | 4.8 |
| csv | csv.lua:89 | while | 0i | 14 | nc: call:lua,other:len,other:misc | CALLx1 LENx1 LOADNILx1 | 112056 | 4002.0 | 3.2 | 3.2 |
| deltablue | deltablue.lua:390 | for | 0i | 4 | nc: call:leaf,self | CALLx1 SELFx1 | 2675200 | 86.9 | 14.1 | 14.1 |
| deltablue | deltablue.lua:460 | while | 0i | 26 | nc: call:C,call:cold,call:leaf,call:lua,field,global,other:bool,other:len,other:return,self | CALLx6 GETFIELDx2 GETTABUPx1 LENx1 LOADFALSEx1 RETURN1x1 SELFx5 | 268840 | 2.4 | 4.2 | 4.2 |
| deltablue | deltablue.lua:499 | gfor | 0i | 12 | nc: call:leaf,gfor,other:len,self | CALLx1 LENx1 SELFx1 TFORCALLx1 | 380820 | 1.7 | 2.1 | 2.1 |
| deltablue | deltablue.lua:478 | while | 0 | 46 | nc: call:C,call:leaf,call:lua,field,gfor,global,other:len,self | CALLx7 GETFIELDx4 GETTABUPx3 LENx3 SELFx4 TFORCALLx2 TFORLOOPx2 TFORPREPx2 | 46200 | 52.5 | 2.4 | 1.1 |
| deltablue | deltablue.lua:436 | repeat | 2i | 13 | nc: call:C,call:leaf,field,global,other:len,repeat,self | CALLx2 GETFIELDx2 GETTABUPx1 LENx1 SELFx1 | 68640 | 62.4 | 1.0 | 1.0 |
| deltablue | deltablue.lua:554 | for | 0i | 30 | nc: alloc,call:lua,global,other:len | CALLx4 CONCATx2 GETTABUPx4 LENx1 | 22000 | 100.0 | 0.8 | 0.8 |
| deltablue | deltablue.lua:487 | gfor | 1i | 16 | nc: call:leaf,call:lua,gfor,other:len,self | CALLx3 LENx1 SELFx3 TFORCALLx1 | 89320 | 2.0 | 0.8 | 0.8 |
| deltablue | deltablue.lua:436 | while | 0 | 27 | nc: call:C,call:leaf,call:lua,field,global,inner,other:len,self | CALLx5 GETFIELDx2 GETTABUPx1 JMPx2 LENx1 SELFx4 SETFIELDx1 | 68640 | 62.4 | 2.1 | 0.8 |
| eventsim | eventsim.lua:59 | while | 1i | 28 | nc: call:leaf | CALLx2 | 2516032 | 8.4 | 33.4 | 33.4 |
| eventsim | eventsim.lua:34 | while | 1i | 17 | nc: call:leaf,call:math,field,global | CALLx2 GETFIELDx1 GETTABUPx1 | 510426 | 1.7 | 4.5 | 4.5 |
| eventsim | eventsim.lua:192 | while | 0i | 27 | nc: call:cold,call:lua,field,global,self | CALLx3 GETFIELDx5 GETTABUPx4 SELFx1 SETTABUPx2 | 299378 | 299378.0 | 4.3 | 4.3 |
| eventsim | eventsim.lua:139 | while | 0i | 26 | nc: call:leaf,call:lua,field,self | CALLx3 GETFIELDx7 SELFx3 SETFIELDx1 | 241697 | 1.6 | 2.0 | 2.0 |
| funcs | funcs.lua:50 | for | 0i | 12 | nc: call:C,call:leaf,call:lua,field | CALLx3 GETFIELDx1 | 960002 | 2.0 | 16.0 | 16.0 |
| funcs | funcs.lua:21 | for | 0i | 10 | nc: call:C,other:misc | CALLx1 VARARGx1 | 528004 | 6.3 | 5.3 | 5.3 |
| funcs | funcs.lua:67 | for | 0i | 11 | nc: call:leaf,other:len | CALLx1 LENx1 | 480000 | 200.0 | 4.7 | 4.7 |
| funcs | funcs.lua:186 | gfor | 1i | 10 | nc: gfor,other:len | LENx1 TFORCALLx1 | 480000 | 200.0 | 4.0 | 4.0 |
| funcs | funcs.lua:60 | for | 0i | 5 | nc: call:lua | CALLx1 | 490786 | 63.0 | 3.4 | 3.4 |
| funcs | funcs.lua:73 | for | 0i | 6 | nc: call:leaf | CALLx1 | 235197 | 98.0 | 2.0 | 2.0 |
| funcs | funcs.lua:206 | gfor | 1i | 13 | nc: call:lua,gfor | CALLx1 TFORCALLx1 | 146400 | 61.0 | 1.8 | 1.8 |
| funcs | funcs.lua:40 | for | 0i | 6 | nc: global | GETTABUPx1 | 244801 | 3.0 | 1.7 | 1.7 |
| funcs | funcs.lua:193 | gfor | 1i | 8 | nc: gfor | TFORCALLx1 | 240000 | 100.0 | 1.3 | 1.3 |
| funcs | funcs.lua:200 | gfor | 1i | 9 | nc: call:lua,gfor,other:misc | CALLx1 LOADNILx1 TFORCALLx1 | 81600 | 34.0 | 0.8 | 0.8 |
| havlak | havlak.lua:227 | gfor | 1i | 31 | nc: call:leaf,field,gfor,other:len | CALLx1 GETFIELDx4 LENx2 TFORCALLx1 | 301840 | 1.5 | 11.8 | 11.8 |
| havlak | havlak.lua:248 | for | 0 | 151 | nc: alloc,call:C,call:leaf,call:lua,field,gfor,global,inner,other:bool,other:len,other:return,self | CALLx10 EXTRAARGx3 FORLOOPx1 FORPREPx1 GETFIELDx13 GETTABUPx3 JMPx1 LENx9 LFALSESKIPx1 LOADTRUEx1 NEWTABLEx3 RETURNx1 SELFx6 SETFIELDx1 TFORCALLx3 TFORLOOPx3 TFORPREPx3 | 202860 | 36.0 | 33.4 | 11.7 |
| havlak | havlak.lua:278 | gfor | 2i | 42 | nc: call:leaf,call:lua,field,gfor,other:len,self | CALLx2 GETFIELDx5 LENx3 SELFx1 TFORCALLx1 | 236544 | 1.2 | 8.0 | 8.0 |
| havlak | havlak.lua:270 | while | 1 | 63 | nc: call:C,call:leaf,call:lua,field,gfor,global,other:len,other:return,self | CALLx3 GETFIELDx8 GETTABUPx1 LENx5 RETURNx1 SELFx1 TFORCALLx1 TFORLOOPx1 TFORPREPx1 | 394492 | 1.9 | 15.2 | 7.2 |
| havlak | havlak.lua:205 | gfor | 0i | 13 | nc: call:lua,gfor | CALLx1 TFORCALLx1 | 301840 | 1.5 | 5.2 | 5.2 |
| havlak | havlak.lua:191 | for | 0i | 16 | nc: alloc,call:lua,field,global | CALLx1 EXTRAARGx4 GETTABUPx1 NEWTABLEx4 SETFIELDx2 | 202860 | 36.0 | 5.1 | 5.1 |
| havlak | havlak.lua:220 | for | 0 | 47 | nc: call:C,call:leaf,field,gfor,global,other:len | CALLx2 GETFIELDx6 GETTABUPx1 LENx2 TFORCALLx1 TFORLOOPx1 TFORPREPx1 | 202860 | 36.0 | 16.9 | 5.1 |
| havlak | havlak.lua:299 | gfor | 1i | 18 | nc: call:leaf,call:lua,field,gfor,self | CALLx3 GETFIELDx4 SELFx3 TFORCALLx1 | 191632 | 3.2 | 4.6 | 4.6 |
| havlak | havlak.lua:155 | while | 0i | 14 | nc: field,other:len | GETFIELDx5 LENx1 | 349860 | 1.2 | 2.1 | 2.1 |
| havlak | havlak.lua:252 | gfor | 1i | 18 | nc: call:lua,gfor,other:len,self | CALLx1 LENx1 SELFx1 TFORCALLx1 | 59528 | 0.3 | 1.5 | 1.5 |
| havlak | havlak.lua:214 | gfor | 0i | 4 | nc: gfor | TFORCALLx1 | 202860 | 36.0 | 1.3 | 1.3 |
| havlak | havlak.lua:117 | gfor | 0i | 16 | nc: call:leaf,call:lua,call:math,field,gfor,global,self | CALLx3 GETFIELDx3 GETTABUPx1 SELFx1 TFORCALLx1 | 42588 | 1.0 | 1.2 | 1.2 |
| havlak | havlak.lua:410 | gfor | 1i | 13 | nc: field,gfor,other:len | GETFIELDx4 LENx1 TFORCALLx1 | 42616 | 1522.0 | 0.7 | 0.7 |
| lcs | lcs.lua:97 | for | 1i | 27 | nc: call:math,call:string,self | CALLx2 SELFx1 | 3826841 | 346.8 | 58.2 | 58.2 |
| lcs | lcs.lua:60 | for | 1i | 23 | nc: call:string,other:bool,self | CALLx1 SELFx1 TESTSETx1 | 3826825 | 346.9 | 34.3 | 34.3 |
| lcs | lcs.lua:53 | for | 1i | 2 | given-up entries 70 regs 2 int + 0 flt deopt m0/a0/t64/y0 |  | 3848922 | 347.9 | 6.4 | 6.4 |
| listrec | listrec.lua:40 | while | 0i | 9 | nc: field,other:bool,other:return | GETFIELDx2 LOADTRUEx1 RETURN1x1 | 18773100 | 7.4 | 60.4 | 60.4 |
| listrec | listrec.lua:31 | while | 0i | 7 | nc: field | GETFIELDx2 | 550800 | 306.0 | 1.9 | 1.9 |
| listrec | listrec.lua:62 | while | 0i | 9 | nc: call:leaf,field | CALLx1 GETFIELDx2 | 270900 | 301.0 | 1.5 | 1.5 |
| lzw | lzw.lua:46 | for | 0i | 30 | nc: alloc,call:lua,call:string,other:len,self | CALLx2 CONCATx1 LENx1 SELFx1 | 3024126 | 29941.8 | 56.4 | 56.4 |
| lzw | lzw.lua:79 | for | 0i | 51 | nc: alloc,call:cold,call:lua,call:string,global,other:len,other:misc,self | CALLx5 CONCATx4 GETTABUPx2 LENx1 LOADNILx1 SELFx2 | 618543 | 6124.2 | 16.1 | 16.1 |
| lzw | lzw.lua:23 | for | 0i | 27 | nc: call:leaf,other:len | CALLx2 LENx4 | 600000 | 6000.0 | 14.8 | 14.8 |
| matmul | matmul.lua:63 | for | 2i | 7 | compiled entries 176400 regs 2 int + 3 flt |  | 37044000 | 210.0 | 75.3 | 75.3 |
| matmul | matmul.lua:43 | for | 2i | 8 | rejected (non-numeric-operand@L43) entries 0 regs 0 int + 0 flt |  | 9261008 | 210.0 | 22.6 | 22.6 |
| matmul | matmul.lua:60 | for | 1 | 15 | nc: inner | FORLOOPx1 FORPREPx1 | 176400 | 210.0 | 75.9 | 0.6 |
| minivm | minivm.lua:87 | repeat | 1 | 256 | nc: alloc,call:cold,field,global,inner,notcompiled,other:return,repeat | CALLx2 CONCATx1 EXTRAARGx2 FORLOOPx1 FORPREPx1 GETFIELDx2 GETTABUPx2 NEWTABLEx2 RETURNx1 SETFIELDx2 | 3002754 | 1000918.0 | 36.5 | 36.5 |
| minivm | minivm.lua:247 | while | 0i | 20 | nc: alloc,call:cold,call:lua,field,global | CALLx2 CONCATx1 GETFIELDx3 GETTABUPx1 | 3002757 | 1000919.0 | 20.9 | 20.9 |
| queens | queens.lua:30 | for | 0i | 42 | nc: call:lua,other:bool | CALLx1 LOADFALSEx2 LOADTRUEx2 | 17640240 | 9.7 | 94.0 | 94.0 |
| raytrace | raytrace.lua:104 | for | 0i | 14 | nc: call:lua,self | CALLx1 SELFx1 | 818955 | 5.0 | 8.0 | 8.0 |
| raytrace | raytrace.lua:158 | for | 1i | 83 | nc: call:leaf,call:lua,call:math,field,self | CALLx9 GETFIELDx3 SELFx1 | 58800 | 280.0 | 3.8 | 3.8 |
| rbtree | rbtree.lua:20 | while | 2i | 7 | nc: field | GETFIELDx2 | 8410817 | 1.4 | 25.0 | 25.0 |
| rbtree | rbtree.lua:20 | while | 1 | 11 | nc: field,inner | GETFIELDx3 JMPx1 | 8410817 | 3.0 | 39.7 | 14.7 |
| rbtree | rbtree.lua:78 | while | 2i | 8 | nc: field | GETFIELDx2 | 3323564 | 1.9 | 13.5 | 13.5 |
| rbtree | rbtree.lua:78 | while | 1 | 13 | nc: field,inner | GETFIELDx4 JMPx1 | 3323564 | 1.9 | 18.8 | 5.3 |
| rbtree | rbtree.lua:302 | for | 1i | 22 | nc: call:leaf,call:lua,self | CALLx3 SELFx2 | 240000 | 20000.0 | 2.9 | 2.9 |
| rbtree | rbtree.lua:100 | while | 3i | 20 | nc: field,other:bool | GETFIELDx7 LOADFALSEx2 SETFIELDx3 | 403268 | 1.2 | 2.3 | 2.3 |
| rbtree | rbtree.lua:293 | for | 1i | 10 | nc: call:leaf,call:lua,self | CALLx2 SELFx1 | 240000 | 20000.0 | 1.9 | 1.9 |
| rbtree | rbtree.lua:156 | while | 3i | 32 | nc: call:leaf,field,other:bool,self | CALLx1 GETFIELDx11 LOADFALSEx1 SELFx1 SETFIELDx3 | 143788 | 1.1 | 0.9 | 0.9 |
| rbtree | rbtree.lua:310 | for | 1i | 8 | nc: call:lua,self | CALLx1 SELFx1 | 120000 | 10000.0 | 0.6 | 0.6 |
| rbtree | rbtree.lua:100 | while | 1 | 46 | nc: call:leaf,field,inner,other:bool,self | CALLx2 GETFIELDx11 JMPx2 LOADFALSEx5 SELFx2 SETFIELDx8 | 403268 | 1.2 | 3.2 | 0.6 |
| template | template.lua:74 | for | 0 | 77 | nc: alloc,call:C,call:lua,call:mixed,call:string,field,global,inner,other:len | CALLx8 EXTRAARGx1 FORLOOPx1 FORPREPx1 GETFIELDx6 GETTABUPx3 LENx7 NEWTABLEx1 SETFIELDx1 | 971313 | 11.5 | 44.3 | 40.7 |
| template | template.lua:62 | for | 0 | 21 | nc: call:C,call:string,gfor,global,other:misc,other:return,self | CALLx2 GETTABUPx1 LOADNILx1 RETURNx1 SELFx1 TFORCALLx1 TFORLOOPx1 TFORPREPx1 | 735652 | 1.7 | 27.2 | 15.2 |
| template | template.lua:64 | gfor | 1i | 11 | nc: call:C,gfor,global,other:misc | CALLx1 GETTABUPx1 LOADNILx1 TFORCALLx1 | 769253 | 1.0 | 12.0 | 12.0 |
| template | template.lua:162 | for | 2i | 10 | nc: call:string,self | CALLx1 SELFx1 | 428563 | 38.3 | 7.8 | 7.8 |
| template | template.lua:135 | for | 0i | 32 | nc: alloc,call:leaf,field,other:len | CALLx3 EXTRAARGx1 LENx1 NEWTABLEx1 SETFIELDx4 | 73027 | 6.5 | 4.7 | 4.7 |
| template | template.lua:89 | for | 1i | 22 | nc: alloc,call:lua,field,other:len | CALLx1 EXTRAARGx1 GETFIELDx1 LENx4 NEWTABLEx1 SETFIELDx1 | 73029 | 6.5 | 3.6 | 3.6 |
| wordfreq | wordfreq.lua:43 | for | 0i | 74 | nc: alloc,call:leaf,call:math,call:string,field,global,other:len,self | CALLx9 CONCATx1 GETFIELDx1 GETTABUPx1 LENx5 SELFx3 | 840000 | 6000.0 | 37.0 | 37.0 |
| wordfreq | wordfreq.lua:65 | gfor | 0i | 13 | nc: call:string,gfor,self | CALLx1 SELFx1 TFORCALLx1 | 840000 | 6000.0 | 9.2 | 9.2 |
| wordfreq | wordfreq.lua:98 | for | 1i | 12 | nc: call:cold,global | CALLx1 GETTABUPx1 | 188409 | 1345.8 | 1.8 | 1.8 |
| wordfreq | wordfreq.lua:75 | gfor | 0i | 6 | nc: gfor,other:len | LENx1 TFORCALLx1 | 188549 | 1346.8 | 1.0 | 1.0 |

## Given-up regions: the guards that failed

| program | loop | status | guard | reason | deopts | observed |
|:--|:--|:--|:--|:--|--:|:--|
| sieve | sieve.lua:9 | given-up | pc 6 SETTABLE L9 | table | 64 | value/result types bool; int key outside array part 1380 of 18050500 execs |
| bigint | bigint.lua:25 | given-up | pc 32 SETTABLE L30 | table | 50 | value/result types int; int key outside array part 28671 of 392263 execs |
| bigint | bigint.lua:25 | given-up | pc 29 SETTABLE L27 | table | 13 | value/result types int; int key outside array part 28146 of 385561 execs |
| bigint | bigint.lua:25 | given-up | pc 11 GETTABLE L25 | table | 1 | value/result types int|nil; int key outside array part 13 of 777824 execs |
| lcs | lcs.lua:53 | given-up | pc 14 SETTABLE L53 | table | 64 | value/result types int; int key outside array part 121656 of 3848922 execs |

## Calls inside not-candidate loops (call sites executed in the loop's own body)

| program | loop | loop own% | site | callee | calls | closure |
|:--|:--|--:|:--|:--|--:|:--|
| base64 | base64.lua:83 | 29.6 | L84 CALL via getupval | C string.char | 2100280 | same closure |
| base64 | base64.lua:51 | 33.5 | L51 CALL via getupval | C string.byte | 700663 | same closure |
| base64 | base64.lua:51 | 33.5 | L62 CALL via getupval | C math.floor | 699538 | same closure |
| base64 | base64.lua:51 | 33.5 | L62 CALL via getupval | C math.floor | 699538 | same closure |
| base64 | base64.lua:24 | 36.4 | L29 CALL via getupval | C math.floor | 699538 | same closure |
| base64 | base64.lua:51 | 33.5 | L62 CALL via getupval | C string.char | 699538 | same closure |
| base64 | base64.lua:24 | 36.4 | L27 CALL via getupval | C math.floor | 699538 | same closure |
| base64 | base64.lua:24 | 36.4 | L25 CALL via getupval | C string.byte | 699538 | same closure |
| bigint | bigint.lua:63 | 67.9 | L64 CALL via getupval | C math.floor | 9348538 | same closure |
| bigint | bigint.lua:42 | 27.2 | L44 CALL via getupval | C math.floor | 4990020 | same closure |
| bounce | bounce.lua:72 | 10.4 | L72 CALL via SELF:step | Lua bounce.lua:19 size 90 leaf, 43.1 bc/call, args tab -> bool | 4200000 | same closure |
| closures | closures.lua:52 | 14.1 | L52 CALL via gettable | Lua closures.lua:66 size 7, 5.0 bc/call, args - -> - | 3450000 | varying closure |
| closures | closures.lua:29 | 7.8 | L29 CALL via move | Lua closures.lua:78 size 9 leaf, 5.0 bc/call, args int -> int | 2300000 | varying closure |
| closures | closures.lua:44 | 7.1 | L44 CALL via move | Lua closures.lua:80 size 4 leaf, 2.0 bc/call, args int,int -> int | 1729600 | varying closure |
| closures | closures.lua:101 | 5.5 | L101 CALL via gettable | Lua closures.lua:98 size 5 leaf, 3.0 bc/call, args int -> int | 1150000 | varying closure |
| closures | closures.lua:36 | 5.9 | L37 CALL via move | Lua closures.lua:79 size 8 leaf, 4.0 bc/call, args int -> bool | 1150000 | varying closure |
| closures | closures.lua:60 | 4.7 | L60 CALL via global:select | C select | 1150000 | same closure |
| closures | closures.lua:74 | 3.9 | L74 CALL via move | Lua closures.lua:8 size 8 leaf, 6.0 bc/call, args - -> int | 1150000 | varying closure |
| closures | closures.lua:107 | 5.5 | L108 CALL via move | Lua closures.lua:8 size 8 leaf, 6.0 bc/call, args - -> int | 575000 | varying closure |
| coroutines | coroutines.lua:169 | 23.4 | L170 CALL via SELF:pop | Lua coroutines.lua:118 size 18 leaf, 12.8 bc/call, args tab -> tab|nil|oth | 1020300 | same closure |
| coroutines | coroutines.lua:26 | 7.7 | L26 CALL via getupval | Lua coroutines.lua:70 size 6 leaf, 3.0 bc/call, args int -> int | 1000000 | varying closure |
| coroutines | coroutines.lua:18 | 5.1 | L18 CALL via getupval | C coroutine.yield | 1000000 | same closure |
| coroutines | coroutines.lua:34 | 8.4 | L34 CALL via getupval | Lua coroutines.lua:71 size 8 leaf, 4.0 bc/call, args int -> bool | 1000000 | varying closure |
| coroutines | coroutines.lua:26 | 7.7 | L26 CALL via getupval | C coroutine.yield | 1000000 | same closure |
| coroutines | coroutines.lua:169 | 6.4 | L178 CALL via SELF:push | Lua coroutines.lua:113 size 8 leaf, 7.0 bc/call, args tab,tab|oth -> - | 997500 | same closure |
| coroutines | coroutines.lua:45 | 4.5 | L46 CALL via getupval | C coroutine.yield | 500300 | same closure |
| coroutines | coroutines.lua:34 | 8.4 | L35 CALL via getupval | C coroutine.yield | 500300 | same closure |
| csv | csv.lua:52 | 41.8 | L52 CALL via SELF:sub | C string.sub | 784196 | same closure |
| csv | csv.lua:52 | 41.8 | L74 CALL via SELF:sub | C string.sub | 784196 | same closure |
| csv | csv.lua:52 | 41.8 | L71 CALL via SELF:sub | C string.sub | 719636 | same closure |
| csv | csv.lua:52 | 41.8 | L70 CALL via SELF:find | C string.find | 719636 | same closure |
| csv | csv.lua:57 | 5.6 | L57 CALL via SELF:find | C string.find | 115146 | same closure |
| csv | csv.lua:57 | 5.6 | L59 CALL via SELF:sub | C string.sub | 115146 | same closure |
| csv | csv.lua:57 | 5.6 | L60 CALL via SELF:sub | C string.sub | 115146 | same closure |
| csv | csv.lua:89 | 3.2 | L91 CALL via getupval | Lua csv.lua:49 size 97 loops allocates, 196.8 bc/call, args str,int -> tab | 112028 | same closure |
| deltablue | deltablue.lua:390 | 14.1 | L390 CALL via SELF:execute | Lua deltablue.lua:220 size 1 leaf, 1.0 bc/call, args tab -> - | 2675200 | varying closure |
| deltablue | deltablue.lua:499 | 2.1 | L499 CALL via SELF:is_satisfied | Lua deltablue.lua:275 size 8 leaf, 5.0 bc/call, args tab -> bool | 156640 | varying closure |
| deltablue | deltablue.lua:460 | 4.2 | L461 CALL via field:remove | C table.remove | 156640 | same closure |
| deltablue | deltablue.lua:460 | 4.2 | L467 CALL via SELF:add_constraints_consuming_to | Lua deltablue.lua:496 size 19 loops, 14.0 bc/call, args tab,tab,... -> - | 156640 | same closure |
| deltablue | deltablue.lua:460 | 4.2 | L467 CALL via SELF:output | Lua deltablue.lua:287 size 10 leaf, 5.0 bc/call, args tab -> tab | 156640 | varying closure |
| deltablue | deltablue.lua:460 | 4.2 | L466 CALL via SELF:recalculate | Lua deltablue.lua:291 size 17, 15.3 bc/call, args tab -> - | 156640 | varying closure |
| deltablue | deltablue.lua:460 | 4.2 | L462 CALL via SELF:output | Lua deltablue.lua:287 size 10 leaf, 5.0 bc/call, args tab -> tab | 156640 | varying closure |
| eventsim | eventsim.lua:59 | 33.4 | L64 CALL via getupval | Lua eventsim.lua:21 size 19 leaf, 8.0 bc/call, args tab,tab -> bool | 2383600 | same closure |
| eventsim | eventsim.lua:59 | 33.4 | L61 CALL via getupval | Lua eventsim.lua:21 size 19 leaf, 8.0 bc/call, args tab,tab -> bool | 2368958 | same closure |
| eventsim | eventsim.lua:34 | 4.5 | L36 CALL via getupval | Lua eventsim.lua:21 size 19 leaf, 8.0 bc/call, args tab,tab -> bool | 509385 | same closure |
| eventsim | eventsim.lua:34 | 4.5 | L35 CALL via field:floor | C math.floor | 509385 | same closure |
| eventsim | eventsim.lua:192 | 4.3 | L192 CALL via SELF:pop | Lua eventsim.lua:46 size 49 loops, 157.8 bc/call, args tab -> tab|nil | 299378 | same closure |
| eventsim | eventsim.lua:192 | 4.3 | L199 CALL via gettable | Lua eventsim.lua:150 size 62 allocates, 34.7 bc/call, args tab -> - | 299377 | varying closure |
| eventsim | eventsim.lua:139 | 2.0 | L139 CALL via SELF:queue_length | Lua eventsim.lua:119 size 8 leaf, 5.0 bc/call, args tab -> int | 148950 | same closure |
| eventsim | eventsim.lua:139 | 2.0 | L140 CALL via SELF:account_queue | Lua eventsim.lua:123 size 15, 12.0 bc/call, args tab -> - | 92737 | same closure |
| funcs | funcs.lua:50 | 16.0 | L50 CALL via getupval | Lua funcs.lua:14 size 12 allocates, 10.0 bc/call, args - -> tab | 960002 | same closure |
| funcs | funcs.lua:50 | 16.0 | L50 CALL via gettable | Lua funcs.lua:165 size 4 leaf, 2.0 bc/call, args int,int -> int | 960002 | varying closure |
| funcs | funcs.lua:50 | 16.0 | L50 CALL via getupval | C table.unpack | 960002 | same closure |
| funcs | funcs.lua:21 | 5.3 | L21 CALL via getupval | C select | 528004 | same closure |
| funcs | funcs.lua:60 | 3.4 | L60 CALL via move | Lua funcs.lua:142 size 6, 4.0 bc/call, args int -> - | 490786 | varying closure |
| funcs | funcs.lua:67 | 4.7 | L67 CALL via move | Lua funcs.lua:189 size 8 leaf, 4.0 bc/call, args int -> bool | 480000 | varying closure |
| funcs | funcs.lua:73 | 2.0 | L73 CALL via move | Lua funcs.lua:190 size 4 leaf, 2.0 bc/call, args int,int -> int | 235197 | varying closure |
| funcs | funcs.lua:206 | 1.8 | L206 CALL via move | Lua funcs.lua:130 size 22, 9.1 bc/call, args int -> str | 146400 | same closure |
| havlak | havlak.lua:227 | 11.8 | L229 CALL via move | Lua havlak.lua:196 size 10 leaf, 4.8 bc/call, args int,int -> bool | 301840 | varying closure |
| havlak | havlak.lua:278 | 8.0 | L280 CALL via move | Lua havlak.lua:196 size 10 leaf, 4.8 bc/call, args int,int -> bool | 236544 | varying closure |
| havlak | havlak.lua:278 | 8.0 | L278 CALL via SELF:find_set | Lua havlak.lua:152 size 27 leaf loops allocates, 10.5 bc/call, args tab -> tab | 236544 | same closure |
| havlak | havlak.lua:248 | 11.7 | L251 CALL via global:ipairs | C ipairs | 202860 | same closure |
| havlak | havlak.lua:191 | 5.1 | L193 CALL via global:new | Lua havlak.lua:140 size 11 allocates, 8.0 bc/call, args - -> - | 202860 | same closure |
| havlak | havlak.lua:220 | 5.1 | L226 CALL via global:ipairs | C ipairs | 202860 | same closure |
| havlak | havlak.lua:205 | 5.2 | L206 CALL via getupval | Lua havlak.lua:200 size 31 loops, 29.3 bc/call, args tab,int -> int | 197232 | varying closure |
| havlak | havlak.lua:299 | 4.6 | L300 CALL via SELF:union | Lua havlak.lua:167 size 2 leaf, 2.0 bc/call, args tab,tab -> - | 191632 | same closure |
| heapsort | heapsort.lua:52 | 2.7 | L52 CALL via move | Lua heapsort.lua:104 size 19 leaf, 8.0 bc/call, args tab,tab -> bool | 796200 | varying closure |
| heapsort | heapsort.lua:53 | 2.5 | L53 CALL via move | Lua heapsort.lua:104 size 19 leaf, 8.0 bc/call, args tab,tab -> bool | 762608 | varying closure |
| heapsort | heapsort.lua:82 | 2.1 | L82 CALL via move | Lua heapsort.lua:96 size 6 leaf, 3.0 bc/call, args int,int -> bool | 562494 | varying closure |
| heapsort | heapsort.lua:94 | 1.2 | L94 CALL via move | Lua heapsort.lua:7 size 9 leaf, 6.0 bc/call, args - -> int | 450000 | same closure |
| heapsort | heapsort.lua:37 | 2.2 | L38 CALL via move | Lua heapsort.lua:14 size 37 leaf loops, 200.0 bc/call, args int,int -> - | 449997 | varying closure |
| heapsort | heapsort.lua:72 | 2.0 | L72 CALL via move | Lua heapsort.lua:104 size 19 leaf, 8.0 bc/call, args tab,tab -> bool | 378239 | varying closure |
| json | json.lua:101 | 16.6 | L101 CALL via getupval | C string.byte | 1479445 | same closure |
| json | json.lua:45 | 7.8 | L47 CALL via getupval | Lua json.lua:21 size 19, 16.0 bc/call, args str,tab -> - | 296222 | same closure |
| json | json.lua:45 | 7.8 | L49 CALL via getupval | Lua json.lua:62 size 50 allocates, 11.2 bc/call, args int|flt|tab|str|bool,tab -> - | 296222 | same closure |
| json | json.lua:101 | 16.6 | L104 CALL via getupval | C table.concat | 222481 | same closure |
| json | json.lua:101 | 16.6 | L103 CALL via getupval | C string.sub | 222481 | same closure |
| json | json.lua:151 | 12.9 | L156 CALL via getupval | Lua json.lua:89 size 9, 7.0 bc/call, args str,int -> int | 148111 | same closure |
| json | json.lua:151 | 12.9 | L162 CALL via getupval | C string.byte | 148111 | same closure |
| json | json.lua:151 | 12.9 | L158 CALL via getupval | Lua json.lua:169 size 55, 11.7 bc/call, args str,int -> bool | 148111 | same closure |
| lcs | lcs.lua:97 | 58.2 | L97 CALL via SELF:sub | C string.sub | 3826841 | same closure |
| lcs | lcs.lua:97 | 58.2 | L98 CALL via getupval | C math.min | 3826841 | same closure |
| lcs | lcs.lua:60 | 34.3 | L60 CALL via SELF:byte | C string.byte | 3826825 | same closure |
| listrec | listrec.lua:62 | 1.5 | L63 CALL via getupval | Lua listrec.lua:10 size 6 leaf allocates, 4.0 bc/call, args int,tab|nil -> tab | 270000 | same closure |
| lzw | lzw.lua:46 | 56.4 | L46 CALL via SELF:sub | C string.sub | 3024126 | same closure |
| lzw | lzw.lua:79 | 16.1 | L88 CALL via SELF:sub | C string.sub | 618342 | same closure |
| lzw | lzw.lua:23 | 14.8 | L24 CALL via getupval | Lua lzw.lua:11 size 11 leaf, 7.0 bc/call, args int -> int | 600000 | same closure |
| lzw | lzw.lua:23 | 14.8 | L23 CALL via getupval | Lua lzw.lua:11 size 11 leaf, 7.0 bc/call, args int -> int | 600000 | same closure |
| lzw | lzw.lua:79 | 16.1 | L86 CALL via SELF:sub | C string.sub | 474 | same closure |
| lzw | lzw.lua:79 | 16.1 | L96 CALL via move | Lua lzw.lua:68 size 16 loops allocates, 1544.0 bc/call, args - -> tab | 100 | varying closure |
| lzw | lzw.lua:46 | 56.4 | L56 CALL via getupval | Lua lzw.lua:33 size 16 loops allocates, 1544.0 bc/call, args - -> tab | 100 | same closure |
| minivm | minivm.lua:247 | 20.9 | L252 CALL via move | Lua minivm.lua:205 size 10, 9.0 bc/call, args tab -> - | 3002754 | varying closure |
| nbody | nbody.lua:61 | 74.1 | L64 CALL via getupval | C math.sqrt | 3500000 | same closure |
| nbody | nbody.lua:120 | 1.1 | L120 CALL via move | Lua nbody.lua:55 size 100 loops, 520.0 bc/call, args tab,int,... -> - | 350000 | same closure |
| queens | queens.lua:30 | 94.0 | L34 CALL via getupval | Lua queens.lua:19 size 71 loops, 117.9 bc/call, args int -> - | 1870360 | varying closure |
| raytrace | raytrace.lua:104 | 8.0 | L105 CALL via SELF:intersect | Lua raytrace.lua:68 size 28, 20.8 bc/call, args tab,tab,... -> flt|nil | 818955 | varying closure |
| raytrace | raytrace.lua:158 | 3.8 | L160 CALL via move | Lua raytrace.lua:14 size 10 allocates, 7.0 bc/call, args num,num,... -> - | 58800 | same closure |
| raytrace | raytrace.lua:158 | 3.8 | L160 CALL via SELF:normalized | Lua raytrace.lua:31 size 9, 7.0 bc/call, args tab -> tab | 58800 | same closure |
| raytrace | raytrace.lua:158 | 3.8 | L163 CALL via move | Lua raytrace.lua:137 size 11 leaf, 3.0 bc/call, args flt -> flt | 58800 | same closure |
| raytrace | raytrace.lua:158 | 3.8 | L163 CALL via move | C math.floor | 58800 | same closure |
| raytrace | raytrace.lua:158 | 3.8 | L162 CALL via move | Lua raytrace.lua:137 size 11 leaf, 3.0 bc/call, args flt -> flt | 58800 | same closure |
| raytrace | raytrace.lua:158 | 3.8 | L161 CALL via move | Lua raytrace.lua:113 size 89, 39.6 bc/call, args tab,tab,... -> tab | 58800 | same closure |
| raytrace | raytrace.lua:158 | 3.8 | L164 CALL via move | Lua raytrace.lua:137 size 11 leaf, 3.0 bc/call, args flt -> flt | 58800 | same closure |
| rbtree | rbtree.lua:302 | 2.9 | L303 CALL via move | Lua rbtree.lua:281 size 11 leaf, 7.0 bc/call, args int -> int | 240000 | same closure |
| rbtree | rbtree.lua:302 | 2.9 | L302 CALL via SELF:get | Lua rbtree.lua:33 size 8, 5.5 bc/call, args tab,int -> int|nil | 240000 | same closure |
| rbtree | rbtree.lua:302 | 2.9 | L303 CALL via SELF:get | Lua rbtree.lua:33 size 8, 5.5 bc/call, args tab,int -> int|nil | 240000 | same closure |
| rbtree | rbtree.lua:293 | 1.9 | L295 CALL via SELF:insert | Lua rbtree.lua:75 size 108 loops allocates, 128.9 bc/call, args tab,int,... -> bool | 240000 | same closure |
| rbtree | rbtree.lua:293 | 1.9 | L293 CALL via move | Lua rbtree.lua:281 size 11 leaf, 7.0 bc/call, args int -> int | 240000 | same closure |
| richards | richards.lua:232 | 15.2 | L234 CALL via SELF:isHeldOrSuspended | Lua richards.lua:76 size 10 leaf, 6.0 bc/call, args tab -> bool | 2132080 | same closure |
| richards | richards.lua:232 | 7.9 | L238 CALL via SELF:run | Lua richards.lua:84 size 25, 11.1 bc/call, args tab -> - | 1315800 | same closure |
| spectralnorm | spectralnorm.lua:24 | 23.5 | L24 CALL via getupval | Lua spectralnorm.lua:5 size 17 leaf, 9.0 bc/call, args int,int -> flt | 10368000 | same closure |
| spectralnorm | spectralnorm.lua:14 | 23.5 | L14 CALL via getupval | Lua spectralnorm.lua:5 size 17 leaf, 9.0 bc/call, args int,int -> flt | 10368000 | same closure |
| strings | strings.lua:64 | 75.8 | L64 CALL via field:byte | C string.byte | 2655826 | same closure |
| strings | strings.lua:64 | 75.8 | L69 CALL via field:char | C string.char | 2655826 | same closure |
| strings | strings.lua:24 | 9.6 | L24 CALL via getupval | Lua strings.lua:15 size 13 leaf, 8.0 bc/call, args int -> int | 400000 | same closure |
| template | template.lua:74 | 40.7 | L75 CALL via global:type | C type | 971313 | same closure |
| template | template.lua:64 | 12.0 | L64 CALL via global:type | C type | 769253 | same closure |
| template | template.lua:62 | 15.2 | L63 CALL via SELF:gmatch | C string.gmatch | 735652 | same closure |
| template | template.lua:74 | 40.7 | L78 CALL via getupval | Lua template.lua:60 size 28 loops, 27.7 bc/call, args tab,str -> int|flt|tab|str | 432341 | same closure |
| template | template.lua:162 | 7.8 | L162 CALL via SELF:byte | C string.byte | 428563 | same closure |
| template | template.lua:74 | 40.7 | L80 CALL via field:filter | C string.upper | 348109 | varying closure |
| template | template.lua:74 | 40.7 | L81 CALL via global:type | C type | 84232 | same closure |
| template | template.lua:74 | 40.7 | L82 CALL via getupval | C string.format | 73030 | same closure |
| wordfreq | wordfreq.lua:43 | 37.0 | L43 CALL via field:floor | C math.floor | 840000 | same closure |
| wordfreq | wordfreq.lua:43 | 37.0 | L43 CALL via getupval | Lua wordfreq.lua:9 size 11 leaf, 7.0 bc/call, args int -> int | 840000 | same closure |
| wordfreq | wordfreq.lua:65 | 9.2 | L65 CALL via SELF:lower | C string.lower | 840000 | same closure |
| wordfreq | wordfreq.lua:43 | 37.0 | L43 CALL via getupval | Lua wordfreq.lua:9 size 11 leaf, 7.0 bc/call, args int -> int | 840000 | same closure |
| wordfreq | wordfreq.lua:43 | 37.0 | L53 CALL via getupval | Lua wordfreq.lua:9 size 11 leaf, 7.0 bc/call, args int -> int | 769758 | same closure |
| wordfreq | wordfreq.lua:43 | 37.0 | L50 CALL via getupval | Lua wordfreq.lua:9 size 11 leaf, 7.0 bc/call, args int -> int | 558596 | same closure |
| wordfreq | wordfreq.lua:43 | 37.0 | L46 CALL via SELF:upper | C string.upper | 70370 | same closure |
| wordfreq | wordfreq.lua:43 | 37.0 | L46 CALL via SELF:sub | C string.sub | 70370 | same closure |

## Field accesses inside not-candidate loops

receiver: invariant = its register is not written in the loop body; value: observed types of the loaded/stored value; table: one table object at that site or several; node: the key's hash node index stable or moving.

| program | loop | access | receiver | value | table | node | execs |
|:--|:--|:--|:--|:--|:--|:--|--:|
| bounce | bounce.lua:72 | L72 SELF .step | per-iteration | (method) | varies | stable | 4200000 |
| coroutines | coroutines.lua:169 | L170 SELF .pop | per-iteration | (method) | varies | stable | 1020300 |
| coroutines | coroutines.lua:169 | L174 GETFIELD .hops | per-iteration | int | varies | stable | 1000000 |
| coroutines | coroutines.lua:169 | L172 GETFIELD .value | per-iteration | int | varies | stable | 1000000 |
| coroutines | coroutines.lua:169 | L173 SETFIELD .hops | per-iteration | int | varies | stable | 1000000 |
| coroutines | coroutines.lua:169 | L172 SETFIELD .value | per-iteration | int | varies | stable | 1000000 |
| coroutines | coroutines.lua:169 | L173 GETFIELD .hops | per-iteration | int | varies | stable | 1000000 |
| coroutines | coroutines.lua:169 | L178 SELF .push | per-iteration | (method) | varies | stable | 997500 |
| coroutines | coroutines.lua:169 | L176 GETFIELD .id | per-iteration | int | varies | stable | 2500 |
| csv | csv.lua:52 | L74 SELF .sub | invariant | (method) | string/non-table | stable | 784196 |
| csv | csv.lua:52 | L52 SELF .sub | invariant | (method) | string/non-table | stable | 784196 |
| csv | csv.lua:52 | L71 SELF .sub | invariant | (method) | string/non-table | stable | 719636 |
| csv | csv.lua:52 | L70 SELF .find | invariant | (method) | string/non-table | stable | 719636 |
| csv | csv.lua:57 | L57 SELF .find | invariant | (method) | string/non-table | stable | 115146 |
| csv | csv.lua:57 | L60 SELF .sub | invariant | (method) | string/non-table | stable | 115146 |
| csv | csv.lua:57 | L59 SELF .sub | invariant | (method) | string/non-table | stable | 115146 |
| csv | csv.lua:106 | L118 GETFIELD .revenue | per-iteration | int|flt | varies | stable | 112000 |
| deltablue | deltablue.lua:390 | L390 SELF .execute | per-iteration | (method) | varies | stable | 2675200 |
| deltablue | deltablue.lua:499 | L499 SELF .is_satisfied | per-iteration | (method) | varies | stable | 156640 |
| deltablue | deltablue.lua:460 | L461 GETFIELD .remove | per-iteration | fun | one table | stable | 156640 |
| deltablue | deltablue.lua:460 | L467 SELF .output | per-iteration | (method) | varies | stable | 156640 |
| deltablue | deltablue.lua:460 | L467 SELF .add_constraints_consuming_to | invariant | (method) | varies | stable | 156640 |
| deltablue | deltablue.lua:460 | L462 GETFIELD .mark | per-iteration | int | varies | stable | 156640 |
| deltablue | deltablue.lua:460 | L462 SELF .output | per-iteration | (method) | varies | stable | 156640 |
| deltablue | deltablue.lua:460 | L466 SELF .recalculate | per-iteration | (method) | varies | stable | 156640 |
| eventsim | eventsim.lua:34 | L35 GETFIELD .floor | per-iteration | fun | one table | stable | 509385 |
| eventsim | eventsim.lua:192 | L192 SELF .pop | per-iteration | (method) | one table | stable | 299378 |
| eventsim | eventsim.lua:192 | L199 GETFIELD .kind | per-iteration | str | varies | stable | 299377 |
| eventsim | eventsim.lua:192 | L199 GETFIELD .branch | per-iteration | tab | varies | stable | 299377 |
| eventsim | eventsim.lua:192 | L197 GETFIELD .time | per-iteration | flt | varies | moves | 299377 |
| eventsim | eventsim.lua:192 | L199 GETFIELD .data | per-iteration | tab|nil | varies | moves | 299377 |
| eventsim | eventsim.lua:192 | L194 GETFIELD .time | per-iteration | flt | varies | moves | 299377 |
| eventsim | eventsim.lua:139 | L139 GETFIELD .free_tellers | invariant | int | varies | stable | 241697 |
| funcs | funcs.lua:50 | L50 GETFIELD .n | per-iteration | int | varies | stable | 960002 |
| havlak | havlak.lua:155 | L155 GETFIELD .parent | per-iteration | tab | varies | stable | 349860 |
| havlak | havlak.lua:227 | L234 GETFIELD .has | per-iteration | tab | varies | stable | 242312 |
| havlak | havlak.lua:227 | L235 GETFIELD .has | per-iteration | tab | varies | stable | 242116 |
| havlak | havlak.lua:227 | L236 GETFIELD .list | per-iteration | tab | varies | stable | 242116 |
| havlak | havlak.lua:227 | L236 GETFIELD .list | per-iteration | tab | varies | stable | 242116 |
| havlak | havlak.lua:278 | L279 GETFIELD .dfs_number | per-iteration | int | varies | stable | 236544 |
| havlak | havlak.lua:278 | L278 SELF .find_set | per-iteration | (method) | varies | stable | 236544 |
| havlak | havlak.lua:248 | L249 GETFIELD .bb | per-iteration | tab | varies | stable | 202860 |
| lcs | lcs.lua:97 | L97 SELF .sub | invariant | (method) | string/non-table | stable | 3826841 |
| lcs | lcs.lua:60 | L60 SELF .byte | invariant | (method) | string/non-table | stable | 3826825 |
| listrec | listrec.lua:40 | L45 GETFIELD .tail | per-iteration | tab|nil | varies | moves | 16245000 |
| listrec | listrec.lua:40 | L44 GETFIELD .tail | per-iteration | tab|nil | varies | moves | 16245000 |
| listrec | listrec.lua:31 | L32 GETFIELD .head | per-iteration | int | varies | stable | 549000 |
| listrec | listrec.lua:31 | L33 GETFIELD .tail | per-iteration | tab|nil | varies | moves | 549000 |
| listrec | listrec.lua:62 | L63 GETFIELD .head | per-iteration | int | varies | stable | 270000 |
| listrec | listrec.lua:62 | L64 GETFIELD .tail | per-iteration | tab|nil | varies | moves | 270000 |
| lzw | lzw.lua:46 | L46 SELF .sub | invariant | (method) | string/non-table | stable | 3024126 |
| lzw | lzw.lua:79 | L88 SELF .sub | per-iteration | (method) | string/non-table | stable | 618342 |
| lzw | lzw.lua:79 | L86 SELF .sub | per-iteration | (method) | string/non-table | stable | 474 |
| minivm | minivm.lua:247 | L247 GETFIELD .halted | invariant | bool | varies | stable | 3002757 |
| minivm | minivm.lua:247 | L248 GETFIELD .pc | invariant | int | varies | stable | 3002754 |
| minivm | minivm.lua:87 | L138 SETFIELD .ret | per-iteration | int | varies | stable | 27573 |
| minivm | minivm.lua:87 | L149 GETFIELD .locals | per-iteration | tab | varies | stable | 27573 |
| minivm | minivm.lua:87 | L138 SETFIELD .locals | per-iteration | tab | varies | stable | 27573 |
| minivm | minivm.lua:87 | L150 GETFIELD .ret | per-iteration | int | varies | stable | 27573 |
| nbody | nbody.lua:61 | L62 GETFIELD .x | per-iteration | flt | varies | stable | 3500000 |
| nbody | nbody.lua:61 | L72 SETFIELD .vy | per-iteration | flt | varies | stable | 3500000 |
| nbody | nbody.lua:61 | L73 SETFIELD .vz | per-iteration | flt | varies | stable | 3500000 |
| nbody | nbody.lua:61 | L72 GETFIELD .vy | per-iteration | flt | varies | stable | 3500000 |
| nbody | nbody.lua:61 | L73 GETFIELD .vz | per-iteration | flt | varies | stable | 3500000 |
| nbody | nbody.lua:61 | L71 GETFIELD .vx | per-iteration | flt | varies | stable | 3500000 |
| nbody | nbody.lua:61 | L71 SETFIELD .vx | per-iteration | flt | varies | stable | 3500000 |
| nbody | nbody.lua:61 | L62 GETFIELD .z | per-iteration | flt | varies | stable | 3500000 |
| raytrace | raytrace.lua:104 | L105 SELF .intersect | per-iteration | (method) | varies | stable | 818955 |
| raytrace | raytrace.lua:158 | L164 GETFIELD .z | per-iteration | flt | varies | stable | 58800 |
| raytrace | raytrace.lua:158 | L163 GETFIELD .y | per-iteration | flt | varies | stable | 58800 |
| raytrace | raytrace.lua:158 | L162 GETFIELD .x | per-iteration | flt | varies | stable | 58800 |
| raytrace | raytrace.lua:158 | L160 SELF .normalized | per-iteration | (method) | varies | stable | 58800 |
| rbtree | rbtree.lua:20 | L21 GETFIELD .key | per-iteration | int | varies | stable | 8163507 |
| rbtree | rbtree.lua:20 | L25 GETFIELD .right | per-iteration | tab | varies | stable | 5614163 |
| rbtree | rbtree.lua:78 | L80 GETFIELD .key | per-iteration | int | varies | stable | 3111365 |
| rbtree | rbtree.lua:20 | L23 GETFIELD .left | per-iteration | tab | varies | stable | 2196654 |
| rbtree | rbtree.lua:78 | L82 GETFIELD .key | per-iteration | int | varies | stable | 1563483 |
| rbtree | rbtree.lua:78 | L81 GETFIELD .left | per-iteration | tab | varies | stable | 1547882 |
| rbtree | rbtree.lua:78 | L83 GETFIELD .right | per-iteration | tab | varies | stable | 1535682 |
| rbtree | rbtree.lua:100 | L100 GETFIELD .red | per-iteration | bool | varies | moves | 403268 |
| richards | richards.lua:232 | L232 GETFIELD .currentTcb | invariant | tab|nil | varies | stable | 2132100 |
| richards | richards.lua:232 | L234 SELF .isHeldOrSuspended | per-iteration | (method) | varies | stable | 2132080 |
| richards | richards.lua:232 | L233 GETFIELD .currentTcb | invariant | tab | varies | stable | 2132080 |
| richards | richards.lua:232 | L237 GETFIELD .id | per-iteration | int | varies | stable | 1315800 |
| richards | richards.lua:232 | L238 SELF .run | per-iteration | (method) | varies | stable | 1315800 |
| richards | richards.lua:232 | L238 SETFIELD .currentTcb | invariant | tab|nil | varies | stable | 1315800 |
| richards | richards.lua:232 | L237 SETFIELD .currentId | invariant | int | varies | moves | 1315800 |
| richards | richards.lua:232 | L235 SETFIELD .currentTcb | invariant | tab | varies | stable | 816280 |
| strings | strings.lua:64 | L64 GETFIELD .byte | per-iteration | fun | one table | stable | 2655826 |
| strings | strings.lua:64 | L69 GETFIELD .char | per-iteration | fun | one table | stable | 2655826 |
| strings | strings.lua:78 | L78 GETFIELD .find | per-iteration | fun | one table | stable | 47140 |
| template | template.lua:62 | L63 SELF .gmatch | invariant | (method) | string/non-table | stable | 735652 |
| template | template.lua:74 | L77 GETFIELD .var | per-iteration | str|nil | varies | moves | 443542 |
| template | template.lua:74 | L79 GETFIELD .filter | per-iteration | nil|fun | varies | moves | 432341 |
| template | template.lua:74 | L78 GETFIELD .var | per-iteration | str | varies | stable | 432341 |
| template | template.lua:162 | L162 SELF .byte | invariant | (method) | string/non-table | stable | 428563 |
| template | template.lua:74 | L80 GETFIELD .filter | per-iteration | fun | varies | stable | 348109 |
| template | template.lua:89 | L90 SETFIELD .index | per-iteration | int | varies | stable | 73029 |
| template | template.lua:89 | L91 GETFIELD .body | invariant | tab | varies | stable | 73029 |
| wordfreq | wordfreq.lua:43 | L43 GETFIELD .floor | per-iteration | fun | one table | stable | 840000 |
| wordfreq | wordfreq.lua:65 | L65 SELF .lower | invariant | (method) | string/non-table | stable | 840000 |
| wordfreq | wordfreq.lua:43 | L46 SELF .upper | per-iteration | (method) | string/non-table | stable | 70370 |
| wordfreq | wordfreq.lua:43 | L46 SELF .sub | per-iteration | (method) | string/non-table | stable | 70370 |
| wordfreq | wordfreq.lua:43 | L46 SELF .sub | per-iteration | (method) | string/non-table | stable | 70370 |
