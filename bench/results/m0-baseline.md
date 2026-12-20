## Benchmark results: m0-baseline

commit febad3d2 (dirty) · Intel(R) Core(TM) i9-14900K · cpu 2 pinned · governor performance / epp performance · 2026-12-20T18:42:14-03:00

| bench | stock (s) | luajit-joff (s) | luajit (s) | luajit-joff x vs stock | luajit x vs stock | stock x vs luajit | luajit-joff x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 1.64 | 2.53 | 0.39 | 0.65 |
| closures | 0.301 | 0.198 | 0.125 | 1.52 | 2.42 | 0.41 | 0.63 |
| fannkuch | 0.299 | 0.243 | 0.065 | 1.23 | 4.56 | 0.22 | 0.27 |
| fib | 0.316 | 0.241 | 0.030 | 1.31 | 10.71 | 0.09 | 0.12 |
| heapsort | 0.292 | 0.234 | 0.107 | 1.25 | 2.72 | 0.37 | 0.46 |
| json | 0.301 | 0.269 | 0.185 | 1.12 | 1.63 | 0.61 | 0.69 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 1.69 | 9.05 | 0.11 | 0.19 |
| nbody | 0.304 | 0.183 | 0.025 | 1.66 | 12.34 | 0.08 | 0.13 |
| richards | 0.314 | 0.218 | 0.045 | 1.44 | 7.06 | 0.14 | 0.20 |
| sieve | 0.301 | 0.280 | 0.103 | 1.07 | 2.92 | 0.34 | 0.37 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 1.32 | 24.79 | 0.04 | 0.05 |
| strings | 0.296 | 0.201 | 0.121 | 1.47 | 2.44 | 0.41 | 0.60 |
| **geomean** |  |  |  | **1.38** | **4.88** | **0.20** | **0.28** |

Times are the MIN wall-clock seconds of 3 runs (every run's output verified). 'x vs B' = B_time / engine_time (>1 means faster than B). '~' = noisy (stddev > 5% of median).
