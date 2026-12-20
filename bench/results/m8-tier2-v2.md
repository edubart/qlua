## Benchmark results: m8-tier2-v2

commit 0f4fbb5a · Intel(R) Core(TM) i9-14900K · cpu 2 pinned · governor performance / epp performance · 2026-12-20T20:48:05-03:00

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.250 | 0.135~ | 1.64 | 2.53 | 1.55 | 2.87 | 0.39 | 0.65 | 0.61 | 1.13 |
| closures | 0.301 | 0.198 | 0.125 | 0.279 | 0.115~ | 1.52 | 2.42 | 1.08 | 2.61 | 0.41 | 0.63 | 0.45 | 1.08 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.327~ | 0.102 | 1.23 | 4.56 | 0.91 | 2.92 | 0.22 | 0.27 | 0.20 | 0.64 |
| fib | 0.316 | 0.241 | 0.030 | 0.347 | 0.092~ | 1.31 | 10.71 | 0.91 | 3.45 | 0.09 | 0.12 | 0.09 | 0.32 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.293~ | 0.132~ | 1.25 | 2.72 | 1.00 | 2.21 | 0.37 | 0.46 | 0.37 | 0.81 |
| json | 0.301 | 0.269 | 0.185 | 0.210 | 0.151~ | 1.12 | 1.63 | 1.44 | 2.00 | 0.61 | 0.69 | 0.88 | 1.23 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.334~ | 0.043 | 1.69 | 9.05 | 0.93 | 7.18 | 0.11 | 0.19 | 0.10 | 0.79 |
| nbody | 0.304 | 0.183 | 0.025 | 0.326 | 0.106 | 1.66 | 12.34 | 0.93 | 2.88 | 0.08 | 0.13 | 0.08 | 0.23 |
| richards | 0.314 | 0.218 | 0.045 | 0.309 | 0.096 | 1.44 | 7.06 | 1.02 | 3.28 | 0.14 | 0.20 | 0.14 | 0.46 |
| sieve | 0.301 | 0.280 | 0.103 | 0.305 | 0.164 | 1.07 | 2.92 | 0.99 | 1.83 | 0.34 | 0.37 | 0.34 | 0.63 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.465 | 0.052 | 1.32 | 24.79 | 0.95 | 8.43 | 0.04 | 0.05 | 0.04 | 0.34 |
| strings | 0.296 | 0.201 | 0.121 | 0.173 | 0.116 | 1.47 | 2.44 | 1.71 | 2.54 | 0.41 | 0.60 | 0.70 | 1.04 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.09** | **3.13** | **0.20** | **0.28** | **0.22** | **0.64** |

Times are the MIN wall-clock seconds of 3 runs (every run's output verified). 'x vs B' = B_time / engine_time (>1 means faster than B). '~' = noisy (stddev > 5% of median).

`*` = not measured in this run: numbers reused from m0-baseline (bench/results/<label>.tsv).
