## Benchmark results: m12-audit-rec

commit b63ef692 · Intel(R) Core(TM) i9-14900K · cpu 2 pinned · governor performance / epp performance · 2026-12-20T21:38:26-03:00

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.253 | 0.119 | 1.64 | 2.53 | 1.54 | 3.28 | 0.39 | 0.65 | 0.61 | 1.29 |
| closures | 0.301 | 0.198 | 0.125 | 0.268 | 0.108 | 1.52 | 2.42 | 1.12 | 2.79 | 0.41 | 0.63 | 0.46 | 1.16 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.294 | 0.093 | 1.23 | 4.56 | 1.01 | 3.22 | 0.22 | 0.27 | 0.22 | 0.71 |
| fib | 0.316 | 0.241 | 0.030 | 0.333 | 0.059 | 1.31 | 10.71 | 0.95 | 5.38 | 0.09 | 0.12 | 0.09 | 0.50 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.284~ | 0.117~ | 1.25 | 2.72 | 1.03 | 2.50 | 0.37 | 0.46 | 0.38 | 0.92 |
| json | 0.301 | 0.269 | 0.185 | 0.208~ | 0.140~ | 1.12 | 1.63 | 1.44 | 2.16 | 0.61 | 0.69 | 0.89 | 1.33 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.277 | 0.043 | 1.69 | 9.05 | 1.12 | 7.18 | 0.11 | 0.19 | 0.12 | 0.79 |
| nbody | 0.304 | 0.183 | 0.025 | 0.285 | 0.067 | 1.66 | 12.34 | 1.07 | 4.55 | 0.08 | 0.13 | 0.09 | 0.37 |
| richards | 0.314 | 0.218 | 0.045 | 0.315 | 0.089 | 1.44 | 7.06 | 1.00 | 3.53 | 0.14 | 0.20 | 0.14 | 0.50 |
| sieve | 0.301 | 0.280 | 0.103 | 0.279 | 0.135 | 1.07 | 2.92 | 1.08 | 2.24 | 0.34 | 0.37 | 0.37 | 0.77 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.442 | 0.042 | 1.32 | 24.79 | 1.00 | 10.46 | 0.04 | 0.05 | 0.04 | 0.42 |
| strings | 0.296 | 0.201 | 0.121 | 0.159 | 0.097 | 1.47 | 2.44 | 1.86 | 3.03 | 0.41 | 0.60 | 0.76 | 1.25 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.16** | **3.72** | **0.20** | **0.28** | **0.24** | **0.76** |

Times are the MIN wall-clock seconds of 5 runs (every run's output verified). 'x vs B' = B_time / engine_time (>1 means faster than B). '~' = noisy (stddev > 5% of median).

`*` = not measured in this run: numbers reused from m0-baseline (bench/results/<label>.tsv).
