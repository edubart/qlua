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
| montecarlo | an integer random generator in an object; `exp`, `log`, `sqrt` | ours | odesolve, sunclock, sensorstats |
| array3d | a 3-D array in one table, behind methods that check bounds; an iterator | ours, after array3d of LuaJIT | |
| collatz | integers with `//` and `%`, branches that nobody can predict | ours, after euler14 of LuaJIT | |
| sha256 | 32-bit words: bit operators and rotations | ours, FIPS 180-4; LuaJIT uses md5 | base64 |
| bigint | long integers in arrays: carries, `%` | ours; LuaJIT uses pidigits | |
| neuralnet | float vectors in objects, small functions in a table | ours | |
| imagefilter | integers in one array by row and column; histogram, flood fill | ours | |

| other | what it stresses | origin | replaces |
|:---|:---|:---|:---|
| fib | calls | well known | towers, listrec |
| binarytrees | allocation and collection of small tables | Benchmarks Game | |
| richards | classes, method calls, linked lists | Are We Fast Yet, V8 | deltablue, statemachine |
| bounce | methods that change float fields | Are We Fast Yet | cloth, entities |
| raytrace | temporary vectors made by arithmetic metamethods | ours | polygeom |
| matrixlib | a matrix class: `__index` functions, `__mul`, `#` | ours | |
| havlak | graphs of objects, tables as sets, union-find | Are We Fast Yet | rbtree, roadroute, pathfinding |
| gamelogic | objects of several kinds in one loop, dispatch tables | ours | eventsim, inventory, ruleengine |
| funcs | closures, varargs, iterators, `pcall` | ours | closures, observer, memoize |
| coroutines | generators, pipelines, a scheduler | ours | tasksched, queuesim |
| minivm | an interpreter: long `if` chains, handler tables | ours | scriptlang, exprparser |
| sort | heapsort and quicksort in Lua, `table.sort` with a comparator | ours | heapsort |
| strings | the string library: patterns, `format`, `gsub`, buffers | ours | template, textwrap, markdown, config, luaserial |
| json | a parser and a writer, character by character | ours; Are We Fast Yet has one | csv, csvreport, tokenizer, accesslog |
| knucleotide | short substrings as keys of a hash table | ours, after k-nucleotide of the Benchmarks Game | wordfreq, lzw, lrucache |

Not covered on purpose: programs that mostly wait for one C function (`load`, long `string.rep`), and `string.pack`, `utf8`, integers above 2^53 or `<close>`, which LuaJIT lacks.

## Use

```sh
bench/run.sh                           # everything, about 2 minutes; builds what it needs
bench/run.sh fib nbody:1000            # some programs, one with its own size
bench/run.sh --small                   # short runs (stock takes 1 to 20 ms): does compiling pay off so soon?
bench/run.sh --label current           # keep the results: bench/results/current.{tsv,md}
bench/quick.sh A B                     # two lua binaries: instructions and cycles, 20 s
bench/loops.sh A B                     # the same on 58 small loops
bench/profile.sh                       # where the cycles go, by category and opcode
bench/causes.sh OUT DIR/*.lua          # why they go there: each cause, summed over a folder of programs
```

A run has six engines:

| engine | what |
|:---|:---|
| `stock` | Lua 5.5.1 as released, its own makefile (`build-engines.sh`) |
| `luajit` | the `luajit` in the path |
| `interp` | our release build with `LUA_JIT=0` |
| `tier1` | the same with `LUA_JIT_TIER=1` |
| `jit` | our release build as it is |
| `cost` | a build with `-DLUAJ_STATS`, which counts what compiling costs; its time is not shown |

- Each program has its own P-core, and the engines take turns on it, `--runs` times (3). The report takes the fastest run of each. A run fails if a program prints something else on one engine.
- **Compare engines by wall time**; cycles are user mode only, and LuaJIT spends much of `sieve` in the kernel. **Compare two of our builds by cycles** (`quick.sh`): other load hardly disturbs them.
- Any removal in tier 2 must pass `loops.sh` too: pieces that made no difference on the large programs were worth a factor of two there.
- Peak memory is the largest resident size of the process. Compare with the row of the empty script: executables and allocators differ.
- Compile time is wall time inside the compiler, with the system calls that make code executable.
- The scripts hold a lock on the P-cores (`bench/lib/cpulock.sh`, waiting at most `CPULOCK_WAIT` seconds). Tests use the E-cores and need none.
- Cycles need `perf_event_paranoid` <= 2; `profile.sh` needs `perf`.

## Noise

- The report shows the spread of each program. In `quick.sh`, below 2% on one program is noise, below 5% for `richards` and `nbody`: stock Lua draws a new string-hash seed in every process. A geomean that moves by 1% is real.
- If cycles change and instructions do not, suspect where the code lies in memory. Repeat with another layout before believing it.

## A program

1. Runs as `<engine> file.lua [N]`. The default N takes stock Lua 0.5 to 1 s, never more than 2 s. The first line gives its kind and the size of a short run: `--@ numeric small=60`.
2. Runs unchanged on Lua 5.5 and LuaJIT: Lua 5.1 syntax, integers below 2^53, numbers printed with `string.format`. What only one side has (`//`, bit operators) is chosen when the program is loaded, by replacing text in its source, so that both run the same algorithm: see `sha256` and `collatz`.
3. Is deterministic: no time, no `math.random`, nothing that depends on the order of `pairs`.
4. Prints one line, a checksum of all its work.
5. Needs no `require` and less than 500 MB. Programs from outside keep their author and licence (`programs/LICENSES.md`).
