## Benchmark results: m5-perf-round2

commit 88089549 · Intel(R) Core(TM) i9-14900K · cpu 2 pinned · governor performance / epp performance · 2026-12-20T20:03:30-03:00

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.289 | 0.169 | 1.64 | 2.53 | 1.35 | 2.30 | 0.39 | 0.65 | 0.53 | 0.91 |
| closures | 0.301 | 0.198 | 0.125 | 0.288 | 0.133 | 1.52 | 2.42 | 1.05 | 2.27 | 0.41 | 0.63 | 0.43 | 0.94 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.297 | 0.115 | 1.23 | 4.56 | 1.00 | 2.59 | 0.22 | 0.27 | 0.22 | 0.57 |
| fib | 0.316 | 0.241 | 0.030 | 0.336 | 0.098 | 1.31 | 10.71 | 0.94 | 3.21 | 0.09 | 0.12 | 0.09 | 0.30 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.293 | 0.136 | 1.25 | 2.72 | 1.00 | 2.15 | 0.37 | 0.46 | 0.37 | 0.79 |
| json | 0.301 | 0.269 | 0.185 | 0.267 | 0.221 | 1.12 | 1.63 | 1.13 | 1.36 | 0.61 | 0.69 | 0.69 | 0.84 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.313 | 0.105 | 1.69 | 9.05 | 0.99 | 2.96 | 0.11 | 0.19 | 0.11 | 0.33 |
| nbody | 0.304 | 0.183 | 0.025 | 0.287 | 0.121 | 1.66 | 12.34 | 1.06 | 2.51 | 0.08 | 0.13 | 0.09 | 0.20 |
| richards | 0.314 | 0.218 | 0.045 | 0.309~ | 0.136 | 1.44 | 7.06 | 1.02 | 2.31 | 0.14 | 0.20 | 0.14 | 0.33 |
| sieve | 0.301 | 0.280 | 0.103 | 0.297 | 0.176 | 1.07 | 2.92 | 1.01 | 1.72 | 0.34 | 0.37 | 0.35 | 0.59 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.458 | 0.143 | 1.32 | 24.79 | 0.97 | 3.10 | 0.04 | 0.05 | 0.04 | 0.13 |
| strings | 0.296 | 0.201 | 0.121 | 0.269 | 0.215 | 1.47 | 2.44 | 1.10 | 1.37 | 0.41 | 0.60 | 0.45 | 0.56 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.05** | **2.24** | **0.20** | **0.28** | **0.21** | **0.46** |

Times are the MIN wall-clock seconds of 3 runs (every run's output verified). 'x vs B' = B_time / engine_time (>1 means faster than B). '~' = noisy (stddev > 5% of median).

`*` = not measured in this run: numbers reused from m0-baseline (bench/results/<label>.tsv).
