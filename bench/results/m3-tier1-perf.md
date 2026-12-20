## Benchmark results: m3-tier1-perf

commit 2bb9f9c3 · Intel(R) Core(TM) i9-14900K · cpu 2 pinned · governor performance / epp performance · 2026-12-20T19:46:03-03:00

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.282 | 0.159 | 1.64 | 2.53 | 1.38 | 2.45 | 0.39 | 0.65 | 0.54 | 0.97 |
| closures | 0.301 | 0.198 | 0.125 | 0.287 | 0.135 | 1.52 | 2.42 | 1.05 | 2.24 | 0.41 | 0.63 | 0.43 | 0.93 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.297 | 0.121 | 1.23 | 4.56 | 1.01 | 2.47 | 0.22 | 0.27 | 0.22 | 0.54 |
| fib | 0.316 | 0.241 | 0.030 | 0.337 | 0.098 | 1.31 | 10.71 | 0.94 | 3.22 | 0.09 | 0.12 | 0.09 | 0.30 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.291 | 0.137 | 1.25 | 2.72 | 1.00 | 2.14 | 0.37 | 0.46 | 0.37 | 0.78 |
| json | 0.301 | 0.269 | 0.185 | 0.291 | 0.251 | 1.12 | 1.63 | 1.04 | 1.20 | 0.61 | 0.69 | 0.64 | 0.74 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.313 | 0.131 | 1.69 | 9.05 | 0.99 | 2.37 | 0.11 | 0.19 | 0.11 | 0.26 |
| nbody | 0.304 | 0.183 | 0.025 | 0.300 | 0.196 | 1.66 | 12.34 | 1.01 | 1.55 | 0.08 | 0.13 | 0.08 | 0.13 |
| richards | 0.314 | 0.218 | 0.045 | 0.311 | 0.140 | 1.44 | 7.06 | 1.01 | 2.24 | 0.14 | 0.20 | 0.14 | 0.32 |
| sieve | 0.301 | 0.280 | 0.103 | 0.298 | 0.179 | 1.07 | 2.92 | 1.01 | 1.68 | 0.34 | 0.37 | 0.35 | 0.58 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.460 | 0.148 | 1.32 | 24.79 | 0.96 | 2.98 | 0.04 | 0.05 | 0.04 | 0.12 |
| strings | 0.296 | 0.201 | 0.121 | 0.300 | 0.248 | 1.47 | 2.44 | 0.99 | 1.19 | 0.41 | 0.60 | 0.40 | 0.49 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.03** | **2.05** | **0.20** | **0.28** | **0.21** | **0.42** |

Times are the MIN wall-clock seconds of 3 runs (every run's output verified). 'x vs B' = B_time / engine_time (>1 means faster than B). '~' = noisy (stddev > 5% of median).

`*` = not measured in this run: numbers reused from m0-baseline (bench/results/<label>.tsv).
