# Lazy block versioning: upper bound by measurement (2026-12-22)

Step 1 of the study: nothing was built. Region compiler of 88be44ef; core, ext
and fresh, 17 numeric and 25 other programs. Tools: bench/census/versioning/.

**Result: stop, for all three variants.** Geomean cycles saved at most:

| variant | numeric | other | lines | object code |
|:---|---:|---:|---:|---:|
| A: in place of both tiers | 4.9% | 4.6% | about -300 (estimate) | about -10 KB |
| B: in place of the region compiler | 4.1% | 2.4% | about -100 to -200 (estimate) | -3 to -5 KB of 55 |
| C: only where a guard fails today | 1.1% | 0.4% | about +150 to +200 (estimate) | +2 to +3 KB |

These are bounds, with every new cost at zero; error about 2 points. Not counted:
registers used better or worse than today (not measured). Cycle differences of single
programs under 2 to 3% are noise from code placement.

## How it was measured

- Checks: samples of executed instructions and cycles in JIT code, each machine
  instruction classed by its operands (ann.lua, a heuristic).
- Cycles of checks: builds without them (unsound.patch), timed with bench/run.sh
  where the output stayed right. Type feedback was carried over from earlier
  runs, so that no guard had to fail first; that alone measures the cost of
  failed guards and given-up regions.
- What versioning can know: an interpreter that tracks every fact known on the
  executed path (bbv.h), which is versioning without a cap.

## Per program: percent of cycles

Columns 3, 4, 6: measured by removing the checks from regions (`*`: sampled
share instead, the program did not survive). Column 5: share of the layout and
metatable facts already known on the path. "Bound" B = types + known layout +
failures + 60% of arithmetic on numbers in memory + half of the region compile
time. A = B + half the sampled tier-1 checks whose fact is known (removing the
tier-1 type checks of fib gave 3.4%, sampled 16%). C = failures + arithmetic.

| program | kind | slot types, callee removed | layout, metatable removed | of these known (one activation / through calls) | value tags removed | failures (types learned before) | numbers left in memory | tier 1 type+callee, layout (sampled) | compile t1+t2 | bound B | bound A | bound C |
|:---|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| fannkuch | n | 1.5 | 0.0 | 100/100% | 2.1 | 0.1 | 0.0 | 0.0, 0.0 | 0.8 | 1.8 | 1.8 | 0.1 |
| heapsort | n | 0.0 | 1.0 | 55/80% | 3.6 | 0.0 | 0.0 | 0.8, 0.1 | 4.1 | 2.4 | 3.1 | 0.0 |
| mandelbrot | n | 0.0 | 0.0 | 17/17% | 0.0 | 0.0 | 0.0 | 0.0, 0.0 | 1.1 | 0.4 | 0.4 | 0.0 |
| nbody | n | 1.3 | 12.0 | 22/22% | 4.6 | 0.1 | 0.0 | 0.4, 0.0 | 2.9 | 5.2 | 5.4 | 0.1 |
| sieve | n | 0.0 | 0.0 | 100/100% | -0.1 | 0.1 | 0.0 | 0.0, 0.0 | 0.4 | 0.2 | 0.2 | 0.1 |
| spectralnorm | n | 2.8 | 0.1 | 2/100% | 6.2 | 0.0 | 0.0 | 0.0, 0.0 | 3.0 | 4.0 | 4.0 | 0.0 |
| bigint | n | 0.8 | 0.0 | 5/5% | - | 0.0 | 0.0 | 0.1, 0.0 | 1.3 | 1.3 | 1.4 | 0.0 |
| bounce | n | 0.5 | 10.3 | 67/67% | 12.1 | 0.8 | 0.0 | 2.9, 4.4 | 1.2 | 8.7 | 10.6 | 0.8 |
| lcs | n | 1.9 | 0.0 | 20/20% | 2.4 | 0.0 | 0.0 | 0.2, 0.1 | 1.2 | 2.4 | 2.4 | 0.0 |
| matmul | n | 0.0 | 0.1 | 70/80% | 26.4 | 0.0 | 0.0 | 0.1, 0.0 | 2.2 | 0.9 | 0.9 | 0.0 |
| queens | n | 2.3 | 0.1 | 15/100% | 0.4 | 0.0 | 0.0 | 0.0, 0.0 | 0.5 | 2.5 | 2.6 | 0.0 |
| raytrace | n | 1.0 | 2.5 | 2/17% | - | 1.3 | 0.3 | 5.2, 6.5 | 1.8 | 3.2 | 5.6 | 1.5 |
| leastsq | n | 0.1 | 0.8 | 47/71% | 0.6 | 2.6 | 5.7 | 2.2, 0.5 | 3.7 | 8.2 | 9.4 | 6.0 |
| montecarlo | n | 1.5 | 0.8 | 28/47% | 1.3 | 0.0 | 0.8 | 5.9, 1.5 | 1.4 | 2.7 | 5.5 | 0.5 |
| neuralnet | n | 1.7 | 3.8* | 72/75% | - | 1.7 | 3.1 | 1.1, 0.6 | 5.6 | 10.4 | 11.2 | 3.5 |
| odesolve | n | 3.2* | 0.2* | 62/68% | - | 1.9 | 0.7 | 4.0, 0.5 | 1.6 | 6.3 | 8.1 | 2.3 |
| sunclock | n | 3.0* | 1.1* | 0/0% | - | 4.4 | 0.0 | 2.9, 0.2 | 3.3 | 8.8 | 10.0 | 4.4 |
| binarytrees | o | 0.0 | 0.1 | 17/17% | -0.1 | 0.5 | 0.0 | 5.5, 0.4 | 0.2 | 0.5 | 2.9 | 0.5 |
| closures | o | 1.8* | 0.3* | 0/74% | - | 0.0 | 0.0 | 4.4, 0.6 | 0.9 | 2.1 | 4.4 | 0.0 |
| fib | o | 0.3 | 0.0 | 17/17% | 1.7 | 0.0 | 0.0 | 16.1, 0.0 | 0.2 | 0.3 | 8.3 | 0.0 |
| json | o | 0.0 | 0.0 | 9/28% | -0.7 | 0.3 | 0.0 | 2.4, 1.9 | 0.7 | 0.5 | 1.8 | 0.3 |
| richards | o | 6.2 | 11.5* | 16/28% | - | 1.4 | 0.0 | 3.4, 8.7 | 1.3 | 9.9 | 13.4 | 1.4 |
| strings | o | 0.0 | 0.8 | 3/5% | -0.5 | 0.2 | 0.0 | 2.9, 2.2 | 0.6 | 0.4 | 1.2 | 0.2 |
| base64 | o | 0.5 | 0.3 | 0/0% | -0.1 | 0.0 | 0.0 | 1.6, 0.2 | 0.9 | 0.9 | 1.6 | 0.0 |
| coroutines | o | 0.2 | 0.9 | 46/56% | 0.5 | 0.2 | 0.0 | 1.2, 1.0 | 0.8 | 1.2 | 1.9 | 0.3 |
| csv | o | 0.9 | 0.0 | 4/4% | 0.1 | 0.0 | 0.0 | 1.8, 2.2 | 0.4 | 1.0 | 1.5 | 0.0 |
| deltablue | o | 1.9 | 2.6* | 1/11% | - | 0.1 | 0.0 | 2.6, 6.8 | 3.4 | 3.5 | 4.6 | 0.1 |
| eventsim | o | 5.0 | 2.7 | 35/50% | - | 0.0 | 2.5 | 0.9, 2.3 | 1.7 | 8.1 | 9.4 | 1.5 |
| funcs | o | 0.0 | 0.0 | 9/22% | 0.2 | 0.0 | 0.0 | 2.8, 1.5 | 0.8 | 0.2 | 1.6 | 0.0 |
| havlak | o | 0.0 | 1.0* | 11/15% | - | 0.0 | 0.0 | 1.2, 2.9 | 1.3 | 0.7 | 1.3 | 0.0 |
| listrec | o | 0.0 | 0.0 | 0/13% | 0.1 | 0.3 | 0.0 | 7.4, 14.0 | 0.6 | 0.5 | 3.7 | 0.3 |
| lzw | o | 1.3 | 0.0 | 0/16% | 0.6 | 0.0 | 0.0 | 2.3, 5.1 | 0.4 | 1.4 | 2.7 | 0.0 |
| minivm | o | 3.0 | 10.8 | 31/93% | 4.8 | 0.0 | 0.0 | 2.7, 2.8 | 2.5 | 7.3 | 16.0 | 0.0 |
| rbtree | o | 0.5* | 23.8* | 13/25% | - | 0.0 | 0.0 | 0.8, 9.3 | 3.7 | 5.3 | 9.6 | 0.0 |
| template | o | 0.3 | 0.0 | 14/14% | -0.0 | 0.0 | 0.0 | 1.1, 1.4 | 0.4 | 0.5 | 0.9 | 0.0 |
| towers | o | 0.7 | 0.0 | 18/32% | - | 0.0 | 0.0 | 5.3, 11.7 | 0.7 | 1.0 | 4.1 | 0.0 |
| wordfreq | o | 0.0 | 1.2 | 3/19% | -0.1 | 1.8 | 0.0 | 2.9, 3.3 | 0.5 | 2.1 | 3.8 | 1.8 |
| accesslog | o | 0.0 | 0.5 | 3/6% | 0.1 | 0.1 | 0.0 | 1.0, 1.4 | 0.5 | 0.3 | 0.7 | 0.1 |
| entities | o | 1.5* | 7.3* | 42/42% | - | 1.9 | 0.5 | 2.1, 4.1 | 2.9 | 8.0 | 9.7 | 2.2 |
| markdown | o | 0.1 | 0.0 | 7/7% | -0.1 | 0.1 | 0.0 | 0.3, 0.8 | 0.7 | 0.5 | 0.6 | 0.1 |
| roadroute | o | 3.0 | 0.0 | 23/25% | 1.2 | 0.0 | 0.0 | 5.8, 9.6 | 1.4 | 3.6 | 6.9 | 0.0 |
| scriptlang | o | 0.0 | 0.0 | 0/0% | 0.4 | 0.0 | 0.0 | 3.0, 5.5 | 0.7 | 0.2 | 0.9 | 0.0 |

## Other numbers

- Mean share of executed instructions in checks inside regions, numeric (other):
  slot types 2.8 (0.7), callee 0.5 (0.1), layout 4.2 (2.4), metatable 1.4 (0.3),
  loaded values 4.5 (1.0), bounds 6.2 (0.5), polls and room 4.1 (0.8).
- Tier 1, numeric (other): types 1.4 (3.0), callee 0.2 (1.0), layout 0.8 (3.1).
- Recompiling without a limit: +0.1% cycles (geomean; + is slower). Refusing no
  region: +1.6%, so refusals cost nothing.
- Patching one place in executable memory (two mprotect calls): 1.24 us. All
  compilation now takes 0.2 to 6.9 ms, 0.2 to 5.6% of a run of 28 to 220 ms.
- Removing value tag checks, which versioning cannot: 5.3% on the 12 numeric
  programs that survive (matmul 26%, bounce 12%, spectralnorm 6%).

## Regions given up after three compilations

base64 51; bounce 56 (function); entities 77, 86; heapsort 82; lcs 57;
leastsq 40, 118; neuralnet 80; raytrace 29 (function); roadroute 7, 24,
17 (function); sunclock 48 (first line of the loop or function; each because
type guards kept failing). Refused: 379 region compilations, 225 "too
little in registers" and 154 "nothing in registers", no other reason.
