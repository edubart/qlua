## Benchmark results: m9-perf-round4

commit 909a1e12 · Intel(R) Core(TM) i9-14900K · cpu 2 pinned · governor performance / epp performance · 2026-12-20T20:42:26-03:00

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.258 | 0.134 | 1.64 | 2.53 | 1.51 | 2.91 | 0.39 | 0.65 | 0.59 | 1.15 |
| closures | 0.301 | 0.198 | 0.125 | 0.277 | 0.110 | 1.52 | 2.42 | 1.09 | 2.73 | 0.41 | 0.63 | 0.45 | 1.13 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.297 | 0.092 | 1.23 | 4.56 | 1.01 | 3.24 | 0.22 | 0.27 | 0.22 | 0.71 |
| fib | 0.316 | 0.241 | 0.030 | 0.335 | 0.085 | 1.31 | 10.71 | 0.94 | 3.71 | 0.09 | 0.12 | 0.09 | 0.35 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.287 | 0.126 | 1.25 | 2.72 | 1.02 | 2.32 | 0.37 | 0.46 | 0.37 | 0.85 |
| json | 0.301 | 0.269 | 0.185 | 0.208~ | 0.153 | 1.12 | 1.63 | 1.45 | 1.96 | 0.61 | 0.69 | 0.89 | 1.21 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.324 | 0.046 | 1.69 | 9.05 | 0.96 | 6.67 | 0.11 | 0.19 | 0.11 | 0.74 |
| nbody | 0.304 | 0.183 | 0.025 | 0.304 | 0.104 | 1.66 | 12.34 | 1.00 | 2.91 | 0.08 | 0.13 | 0.08 | 0.24 |
| richards | 0.314 | 0.218 | 0.045 | 0.306~ | 0.096 | 1.44 | 7.06 | 1.03 | 3.28 | 0.14 | 0.20 | 0.15 | 0.46 |
| sieve | 0.301 | 0.280 | 0.103 | 0.291 | 0.150 | 1.07 | 2.92 | 1.03 | 2.01 | 0.34 | 0.37 | 0.35 | 0.69 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.450~ | 0.138~ | 1.32 | 24.79 | 0.98 | 3.20 | 0.04 | 0.05 | 0.04 | 0.13 |
| strings | 0.296 | 0.201 | 0.121 | 0.238~ | 0.135~ | 1.47 | 2.44 | 1.24 | 2.19 | 0.41 | 0.60 | 0.51 | 0.90 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.09** | **2.92** | **0.20** | **0.28** | **0.22** | **0.60** |

Times are the MIN wall-clock seconds of 3 runs (every run's output verified). 'x vs B' = B_time / engine_time (>1 means faster than B). '~' = noisy (stddev > 5% of median).

`*` = not measured in this run: numbers reused from m0-baseline (bench/results/<label>.tsv).
