# Benchmarks

Programs that compare qlua with stock Lua 5.5 and LuaJIT 2.1, a runner made to be used constantly, and a profiler.

## The programs

32 at most, in `bench/programs`. Chosen by what they stress, before our own speed on them was known; one program for each angle. A program is never dropped or added because the JIT is slow or fast on it. To add one, take one out, and say why here.

| numeric | what it stresses | origin | replaces |
|:---|:---|:---|:---|
| nbody | float fields of records, `sqrt` | Benchmarks Game | |
| spectralnorm | a small function in the innermost float loop | Benchmarks Game | |
| mandelbrot | floats in local variables only, loop exits that nobody can predict | Benchmarks Game | |
| fannkuch | permutations in small integer arrays | Benchmarks Game | queens |
| sieve | a large array of booleans, written with a stride | Benchmarks Game, Are We Fast Yet | |
| matmul | dense matrices, by rows and by columns | ours | |
| fft | SciMark FFT: one float array, strides that double, bit reversal | SciMark for Lua | fftfilter |
| sor | SciMark SOR: a stencil over a 2-D grid | SciMark for Lua | lcs (2-D tables) |
| lu | SciMark LU: elimination with pivots, row by row | SciMark for Lua | leastsq |
| sparse | SciMark SPARSE: indices that come from another array | SciMark for Lua | |
| array3d | a 3-D array in one table, behind methods that check bounds; an iterator | ours, after array3d of LuaJIT | |
| sha256 | 32-bit words: bit operators and rotations | ours, FIPS 180-4; LuaJIT uses md5 | base64 |
| bigint | long integers in arrays: carries, `%` | ours; LuaJIT uses pidigits | |
| peak_fit | closures over arrays, called from `map` and `sum`; a small dense solve; `exp`, `log`, `sqrt` | outside, science | montecarlo |
| motor_tuning | small functions with several results, state in closures, a function that gets functions | outside, science | |
| fish_school | objects with methods that change float fields, neighbours in a hash grid | outside, games | bounce, gamelogic |
| photo_filter | flat arrays from index 0, by row and by column; colours as three results | outside, graphics | imagefilter |
| customer_segments | many points of three numbers, nested `ipairs`, a random generator in an object | outside, statistics | neuralnet |
| calendar | integers: division by `math.floor`, `%`, small functions with several results | outside, algorithms | collatz |

| other | what it stresses | origin | replaces |
|:---|:---|:---|:---|
| fib | calls | well known | towers, listrec |
| binarytrees | allocation and collection of small tables | Benchmarks Game | |
| richards | classes, method calls, linked lists | Are We Fast Yet, V8 | deltablue, statemachine |
| raytrace | temporary vectors made by arithmetic metamethods | ours | polygeom |
| matrixlib | a matrix class: `__index` functions, `__mul`, `#` | ours | |
| havlak | graphs of objects, tables as sets, union-find | Are We Fast Yet | rbtree, roadroute, pathfinding |
| funcs | closures, varargs, iterators, `pcall` | ours | closures, observer, memoize |
| coroutines | generators, pipelines, a scheduler | ours | tasksched, queuesim |
| minivm | an interpreter: long `if` chains, handler tables | ours | scriptlang, exprparser |
| sort | heapsort and quicksort in Lua, `table.sort` with a comparator | ours | heapsort |
| strings | the string library: patterns, `format`, `gsub`, buffers | ours | template, textwrap, markdown, config, luaserial |
| json | a parser and a writer, character by character | ours; Are We Fast Yet has one | csv, csvreport, tokenizer, accesslog |
| knucleotide | short substrings as keys of a hash table | ours, after k-nucleotide of the Benchmarks Game | wordfreq, lzw, lrucache |

"Outside": by one of four authors who had not seen the JIT, asked for ordinary numeric programs of their field. They came in on 2026-12-23, because our own numeric programs were not written as other people write. Of 40 such programs and of our 17, so many had:

| habit | 40 outside | our 17 |
|:---|---:|---:|
| `math.f(...)` through the global table, not a local name | 33 | 6 |
| `ipairs` | 31 | 3 |
| index 0, or loops from 0 | 18 | 3 |

They were chosen by field, style and angle, without knowing their times. What left for them was ours, with an angle that a newcomer has too: the generator and the logarithms of montecarlo are in peak_fit and customer_segments, the pixels of imagefilter in photo_filter, the vectors of neuralnet in customer_segments, the divisions of collatz in calendar, the moving objects of bounce and gamelogic in fish_school. Not covered any more: `//` (the tests do), a histogram, and dispatch on the kind of an object but for richards and minivm. array3d stays, though the JIT is slow on it: no other program checks bounds in methods.

**Numbers from before and after this change cannot be compared.** Both sets with the same binary (dd8c437d), geomeans of wall time:

| | JIT vs stock | JIT vs LuaJIT | numeric only, vs stock | vs LuaJIT |
|:---|---:|---:|---:|---:|
| set until 2026-12-22 | 4.70 | 0.76 | 6.15 | 0.80 |
| this set | 4.56 | 0.68 | 5.67 | 0.65 |
| short runs, until 2026-12-22 | 1.95 | 0.76 | 2.16 | 0.71 |
| short runs, this set | 1.91 | 0.72 | 2.02 | 0.65 |

Not covered on purpose: programs that mostly wait for one C function (`load`, long `string.rep`), and `string.pack`, `utf8`, integers above 2^53 or `<close>`, which LuaJIT lacks.

## More programs

Since 2026-12-25, for the second round of optimizations, twice as many programs, so that the JIT is not tuned to the 32 above. They lie in folders of their own, so the numbers of `bench/programs` stay comparable.

| folder | programs | what |
|:---|:---|:---|
| `bench/more` | 19 numeric, 13 other | well-known algorithms, 40 to 300 lines |
| `bench/apps` | 10 numeric, 26 other | small applications from many fields; 18 of them use a real library under a free licence, copied into the file (`apps/LICENSES.md`) |
| `bench/judge` | 12 numeric, 12 other | programs that nobody who worked on the JIT had read in the first round; its merges were judged by them |
| `bench/exam` | 10 numeric, 10 other | the sealed programs of the first round, run once at its end (JIT_REPORT.md) |

```sh
BENCH_DIR=$PWD/bench/more bench/run.sh --label more
BENCH_DIR=$PWD/bench/apps bench/quick.sh A B
```

- The authors were agents that got no source, results or task of the JIT, only a field of work and the rules below. They were asked not to choose constructs by speed. Notes about this project were in the context of some of them, unasked; those who mention it say that they did not use them.
- One of 68 programs was left out, a simulation with coroutines, since `coroutines` and `emergency_ward` do much the same; nobody had timed it on the JIT. None may be dropped or changed because of its speed.
- Unlike the programs above they print several lines, and some depend on `sin`, `exp` or `^` of the C library in the last digits printed.

`judge` and `exam` were opened on 2026-12-25; other unread programs took their place. They are unchanged but for the first line, which got a size for short runs (those of `pool_table`, `tomography`, `epidemic_ages` and `dice_battle` take stock Lua 90 to 190 ms, their least), and keep their names, so earlier results still compare.

First speeds, 6faefa5c, plain `make`, against LuaJIT (above 1 is faster) and stock Lua, geomeans of CPU time corrected for the clock, mean of the 3 lowest of 7 runs (stock: 3), 4 CPUs in the cloud:

| | vs LuaJIT | median | faster in | vs stock |
|:---|---:|---:|---:|---:|
| more, numeric | 1.11 | 1.17 | 13 of 19 | 5.5 |
| more, other | 1.42 | 1.52 | 12 of 13 | 2.8 |
| apps, numeric | 0.96 | 1.06 | 6 of 9 | 3.7 |
| apps, other | 1.38 | 1.40 | 22 of 26 | 2.9 |

Furthest behind LuaJIT: `repository_sha1` 0.32, `simplex_lp` 0.50, `jacobi_eigen` 0.68, `pollard_rho` 0.70, `jpeg_blocks` 0.76, `gaussian_mixture` 0.78, `sales_ftcsv` and `terrain_mesh` 0.82, `order_validation` 0.83.

## Use

```sh
bench/run.sh                           # everything, about 2 minutes; builds what it needs
bench/run.sh fib nbody:1000            # some programs, one with its own size
bench/run.sh --small                   # short runs (stock takes 1 to 20 ms): does compiling pay off so soon?
bench/run.sh --label current           # keep the results: bench/results/current.{tsv,md}
bench/quick.sh A B                     # two lua binaries: instructions and cycles, 20 s
bench/loops.sh A B                     # the same on 59 small loops
bench/profile.sh                       # where the cycles go, by category and opcode
```

A run has six engines:

| engine | what |
|:---|:---|
| `stock` | Lua 5.5.1 as released, its own makefile (`build-engines.sh`), so for any amd64; ours needs x86-64-v3 (`MARCH` in the makefile) |
| `luajit` | the `luajit` in the path |
| `interp` | our release build with `LUA_JIT=0` |
| `tier1` | the same with `LUA_JIT_TIER=1` |
| `jit` | our release build as it is |
| `cost` | a build with `-DLUAJ_STATS`, which counts what compiling costs; its time is not shown |

- Each program has its own P-core, and the engines take turns on it, `--runs` times (5). The report takes the median of the rounds (see "Noise"). A run fails if a program prints something else on one engine.
- **Compare engines by wall time**; cycles are user mode only, and LuaJIT spends much of `sieve` in the kernel. **Compare two of our builds by cycles** (`quick.sh`): other load hardly disturbs them.
- Any removal in tier 2 must pass `loops.sh` too: pieces that made no difference on the large programs were worth a factor of two there.
- Peak memory is the largest resident size of the process. Compare with the row of the empty script: executables and allocators differ.
- Compile time is wall time inside the compiler, with the system calls that make code executable.
- The scripts hold a lock on the P-cores (`bench/lib/cpulock.sh`, waiting at most `CPULOCK_WAIT` seconds). Tests use the E-cores and need none.
- Cycles need `perf_event_paranoid` <= 2; `profile.sh` needs `perf`.

## Noise

The machine has other users. So:

- **Instructions first.** They differ by 0.07% on average between two copies of one binary, on any core and under any load. Use them while developing; measure time when a change is ready.
- **Rounds are compared, not runs.** Each round runs all engines one after the other on one pinned core, every other round in the opposite order; the result is the median of the ratios of the rounds. Two copies of one binary, 9 rounds, 32 programs: at most 1.7% apart, 0.4% on average. The fastest run of each, which these scripts used until 2026-12-23, showed 33% for one program (a lucky run) and over 2% for four.
- **`quick.sh` marks a change (`*`) only if the rounds agree**: 8 of 9, or all of 5. `~N` marks a program whose rounds vary; repeat it alone with more rounds (`quick.sh A B --runs 31 PROGRAM`).
- Benchmarks hold a lock on the P-cores; tests and `soak.sh` stay on the E-cores meanwhile. `quick.sh A A` shows the noise of the moment.
- If cycles change and instructions do not (`layout?`), suspect where the code lies in memory. Repeat with another layout before believing it.

## A program

1. Runs as `<engine> file.lua [N]`. The default N takes stock Lua 0.5 to 1 s, never more than 2 s. The first line gives its kind and the size of a short run: `--@ numeric small=60`.
2. Runs unchanged on Lua 5.5 and LuaJIT: Lua 5.1 syntax, integers below 2^53, numbers printed with `string.format`. What only one side has (bit operators, `//`) is chosen when the program is loaded, by replacing text in its source, so that both run the same algorithm: see `sha256`. One that needs Lua 5.5 has `lua5.5` at the end of its first line, and LuaJIT is left out (`secp256k1_bint`).
3. Is deterministic: no time, no `math.random`, nothing that depends on the order of `pairs`.
4. Prints one line, a checksum of all its work (the other folders: a few lines).
5. Needs no `require` and less than 500 MB. Programs from outside keep their author and licence (`programs/LICENSES.md`).
