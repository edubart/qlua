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

## Suites (until the table above replaces them)

| suite | files | what |
|:---|:---|:---|
| `core` | `bench/*.lua` | the original twelve |
| `ext` | `bench/held/*.lua` | twenty-one more, of many kinds |
| `fresh` | `bench/fresh/*.lua` | ten ordinary programs by an author who had not seen the JIT; may be studied |
| `sealed` | `bench/sealed/*.lua` | the other ten of that set |
| `validation` | `bench/validation/*.lua` | eleven, held out |

**Nobody opens, profiles or tunes against `sealed` and `validation`.** Only their times and whether their output is right are looked at. A gain on the other suites that does not show there is overfitting.

The default is `core` + `ext`; `--suite all` adds `validation`; `fresh` and `sealed` run only when named.

## Use

```sh
bench/build-engines.sh                 # stock Lua, in bench/.build/lua-stock
bench/run.sh --check                   # do all engines print the same?
bench/run.sh --label ref               # time all engines
bench/run.sh --engines qlua-jit --reuse ref --label wip    # only one, the rest from 'ref'
bench/run.sh --compare ref wip
bench/run.sh fib nbody                 # some programs; fib:30 passes 30 as its size
bench/quick.sh A B                     # two lua binaries on core + ext
bench/loops.sh A B                     # two lua binaries on small loops
bench/profile.sh                       # where the cycles go, by category and opcode
bench/run.sh --suite all --jobs 2 --metric wall --label current   # the table of JIT_REPORT.md
```

- `run.sh` pins each program to its own P-core and runs the engines in turn, `--runs` times (3). It keeps the least time of each and checks that every output is the same. Results go to `bench/results/LABEL.{tsv,md}`.
- The metric is user-mode cycles, which other load hardly disturbs. Compare cycles of one engine before and after a change. Compare engines by wall time: cycles leave out the kernel, where LuaJIT spends much of `sieve`.
- `loops.sh` runs short loops in ordinary styles (`bench/lib/loops.lua`). Any removal in tier 2 must pass it: pieces that made no difference on 42 programs were worth a factor of two there.
- Engines are lines `name=command` in `engines.conf`.
- The scripts hold a lock on the P-cores (`bench/lib/cpulock.sh`, waiting at most `CPULOCK_WAIT` seconds). Tests use the E-cores and need none.
- Cycles need `perf_event_paranoid` <= 2; `profile.sh` needs `perf`.

## Noise

- Below 2% on one program is noise, below 5% for `richards`, `nbody`, `eventsim` and `rbtree`: stock Lua draws a new string-hash seed in every process. A geomean that moves by 1% is real.
- LuaJIT varies by 2-6% per process, on `exprparser` by much more.
- If cycles change and instructions do not, suspect code placement. Repeat with another layout before believing it.

## A new program

1. Runs as `<engine> file.lua [N]`; the default N takes stock Lua 0.3 to 0.45 s.
2. Runs unchanged on Lua 5.5 and LuaJIT: Lua 5.1 syntax, integers below 2^53, numbers printed with `string.format`.
3. Is deterministic: no time, no `math.random`, nothing that depends on the order of `pairs`.
4. Prints one line, a checksum of all its work.
5. Is ordinary Lua of 40 to 200 lines without `require`, and uses less than 500 MB.
