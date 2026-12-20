## Benchmark results: m7-tier2

commit 3369bb69 · Intel(R) Core(TM) i9-14900K · cpu 2 pinned · governor performance / epp performance · 2026-12-20T20:22:02-03:00

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.255 | 0.141 | 1.64 | 2.53 | 1.52 | 2.75 | 0.39 | 0.65 | 0.60 | 1.09 |
| closures | 0.301 | 0.198 | 0.125 | 0.276 | 0.116 | 1.52 | 2.42 | 1.09 | 2.60 | 0.41 | 0.63 | 0.45 | 1.08 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.294 | 0.093 | 1.23 | 4.56 | 1.01 | 3.22 | 0.22 | 0.27 | 0.22 | 0.71 |
| fib | 0.316 | 0.241 | 0.030 | 0.333 | 0.097 | 1.31 | 10.71 | 0.95 | 3.27 | 0.09 | 0.12 | 0.09 | 0.31 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.286 | 0.137 | 1.25 | 2.72 | 1.02 | 2.14 | 0.37 | 0.46 | 0.37 | 0.78 |
| json | 0.301 | 0.269 | 0.185 | 0.225 | 0.176 | 1.12 | 1.63 | 1.33 | 1.71 | 0.61 | 0.69 | 0.82 | 1.05 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.277 | 0.043 | 1.69 | 9.05 | 1.12 | 7.14 | 0.11 | 0.19 | 0.12 | 0.79 |
| nbody | 0.304 | 0.183 | 0.025 | 0.285 | 0.117 | 1.66 | 12.34 | 1.07 | 2.59 | 0.08 | 0.13 | 0.09 | 0.21 |
| richards | 0.314 | 0.218 | 0.045 | 0.302 | 0.120 | 1.44 | 7.06 | 1.04 | 2.63 | 0.14 | 0.20 | 0.15 | 0.37 |
| sieve | 0.301 | 0.280 | 0.103 | 0.295 | 0.155 | 1.07 | 2.92 | 1.02 | 1.94 | 0.34 | 0.37 | 0.35 | 0.66 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.443 | 0.137 | 1.32 | 24.79 | 1.00 | 3.23 | 0.04 | 0.05 | 0.04 | 0.13 |
| strings | 0.296 | 0.201 | 0.121 | 0.183 | 0.139 | 1.47 | 2.44 | 1.61 | 2.12 | 0.41 | 0.60 | 0.66 | 0.87 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.13** | **2.74** | **0.20** | **0.28** | **0.23** | **0.56** |

Times are the MIN wall-clock seconds of 3 runs (every run's output verified). 'x vs B' = B_time / engine_time (>1 means faster than B). '~' = noisy (stddev > 5% of median).

`*` = not measured in this run: numbers reused from m0-baseline (bench/results/<label>.tsv).
