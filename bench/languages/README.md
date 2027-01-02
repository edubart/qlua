# LuaJato and other languages

Ten programs that are often used to compare languages, each written in Lua, JavaScript, Python, Ruby and C. They show where LuaJato stands beside the JITs of other dynamic languages, with C as the reference. They are not for tuning the JIT. For that there are the 756 cases of the [suite](../README.md).

```bash
bench/languages/run.py --small --rounds 1        # do all programs run and agree? 3 s
bench/languages/run.py --rounds 5 --out t.tsv    # about 35 minutes
bench/languages/run.py --only fib,sieve --engines luajato,node
```

`run.py` needs Python 3 and the engines. A variable names an engine that is not in the PATH, for example `NODE=/opt/node/bin/node`. The others are `CC`, `LUAJATO` (default `./lua`), `LUA` (default what `bench/build-stock.sh` builds), `LUAJIT`, `PYPY`, `CPYTHON`, `CPYTHON_JIT` and `RUBY` (default `ruby --yjit`).

CPython runs twice, with its JIT off, which is the default, and on. Only a build with `--enable-experimental-jit` has one. In another build both are the same.

## Results

Time as a multiple of that of C, so lower is better. The medians of 5 rounds, measured on 2 January 2027 with v0.2.0.

| Program | C, seconds | LuaJato 0.2 | LuaJIT 2.1 | Node.js 26.15 | PyPy 8.1 | Ruby 4.1, YJIT | Lua 5.5 | CPython 3.15, JIT on | CPython 3.15 |
|:--|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| `binary-trees` | 0.37 | 2.68 | 7.33 | 1.21 | 5.15 | 2.11 | 10.2 | 18.1 | 18.3 |
| `fannkuch-redux` | 0.17 | 1.81 | 2.25 | 1.44 | 3.90 | 12.4 | 12.0 | 14.5 | 26.8 |
| `fasta` | 0.28 | 2.25 | 3.20 | 2.17 | 6.00 | 8.27 | 9.77 | 11.6 | 16.2 |
| `k-nucleotide` | 0.74 | 1.30 | 0.84 | 4.00 | 3.20 | 6.28 | 3.90 | 3.65 | 4.28 |
| `mandelbrot` | 0.21 | 1.03 | 1.17 | 1.14 | 4.61 | 14.8 | 10.7 | 15.0 | 34.9 |
| `n-body` | 0.13 | 1.82 | 2.60 | 1.56 | 8.05 | 32.2 | 40.9 | 48.9 | 84.0 |
| `spectral-norm` | 0.13 | 1.36 | 1.52 | 2.02 | 2.58 | 27.9 | 40.8 | 59.6 | 108.7 |
| `fib` | 0.12 | 5.90 | 4.92 | 6.28 | 37.3 | 7.92 | 41.6 | 43.6 | 62.3 |
| `sieve` | 0.24 | 1.60 | 4.82 | 4.93 | 6.00 | 17.0 | 11.8 | 14.8 | 19.7 |
| `richards` | 0.08 | 8.56 | 7.86 | 2.43 | 4.68 | 7.98 | 49.7 | 24.5 | 47.7 |
| **geometric mean** | | **2.22** | **2.87** | **2.30** | **5.74** | **10.7** | **17.0** | **19.4** | **30.2** |

- **LuaJato and Node.js are level** on average. In runs about four times as long (2 rounds, the sieve unchanged) the means were 2.25 for LuaJato, 2.18 for Node.js, 2.91 for LuaJIT, 5.27 for PyPy and 11.1 for Ruby. Node.js takes about 20 ms to start, which is part of its time above.
- **Single programs** decide much of a mean over ten, and other programs give other ratios. LuaJato is weakest here in `richards` and `fib`.
- **LuaJato knew most of them.** Other versions of these classics are in the suite that the JIT was tuned with.
- **Machine:** a cloud VM with 4 CPUs of an Intel Xeon at 2.3 GHz, Linux. Other machines run beside it, so single times scatter, mostly by less than 15%.
- **Builds:** C, LuaJato, stock Lua, LuaJIT, CPython (`--enable-optimizations --with-lto --enable-experimental-jit`) and Ruby by GCC 16.2.0. Node.js and PyPy are the official binaries.

## The programs

| Program | What it is | What it stresses |
|:--|:--|:--|
| `binary-trees` | Benchmarks Game | allocating small objects, garbage collection |
| `fannkuch-redux` | Benchmarks Game | permutations in small arrays of integers |
| `fasta` | Benchmarks Game | random numbers, search in a small table, building strings |
| `k-nucleotide` | Benchmarks Game | substrings as keys of hash tables |
| `mandelbrot` | Benchmarks Game | floating-point arithmetic |
| `n-body` | Benchmarks Game | floating-point fields of objects |
| `spectral-norm` | Benchmarks Game | calls of small functions, arrays of floats |
| `fib` | the recursive Fibonacci function | calls |
| `sieve` | the sieve of Eratosthenes, as `nsieve` of the old Benchmarks Game | large arrays |
| `richards` | Martin Richards' simulation of an operating system, in the object-oriented form of Octane | method calls, polymorphism |

The ten were chosen before any of them was timed, and none was exchanged afterwards. Reverse-complement, regex-redux and pidigits of the Benchmarks Game are missing because they time library functions, most of them written in C.

## How they stay comparable

- **Same algorithm.** The versions follow each other statement by statement. None skips work, and none replaces a loop by a library function or a slice.
- **Plain data.** Arrays are the language's usual lists, without typed arrays, NumPy or FFI. Records are objects of a class, in Lua tables. Hash tables are the built-in ones. C uses `khash.h` of klib, one of the two tables that the Benchmarks Game allows.
- **One thread, no SIMD by hand, no special options.** C is compiled with `gcc -O2`.
- **Usual style where it costs nothing.** Ruby loops with blocks (`times`, `upto`), as is usual there. They were up to 2.7 times faster than `while`, since YJIT compiles a block that is called often, but not a loop that is still running. Two inner loops use `while`, which was faster there. Strings are built by `table.concat`, by `join` or by appending, whichever is usual and fast in the language.
- **Same output.** `run.py` compares the output of every run with that of C, and the outputs for small sizes equal the files that the Benchmarks Game publishes.

## What is timed

The wall-clock time of whole processes, from start to end. So starting the engine and compiling count, and threads that an engine uses for compiling or collecting garbage help it. Rounds go through all engines in turn, and the result is the median of the rounds.

GCC turns part of the recursion of `fib` into loops, so the distance to C there says more about that than about calls.

`khash.h` is by Attractive Chaos, under the MIT license in its head.
