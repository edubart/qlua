## Benchmark results: held-baseline-orig

commit 4b02338b (dirty) · Intel(R) Core(TM) i9-14900K · cpu 2 pinned · governor performance / epp performance · 2026-12-20T22:51:12-03:00

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.251 | 0.118 | 1.64 | 2.53 | 1.55 | 3.31 | 0.39 | 0.65 | 0.61 | 1.30 |
| closures | 0.301 | 0.198 | 0.125 | 0.268 | 0.105 | 1.52 | 2.42 | 1.12 | 2.87 | 0.41 | 0.63 | 0.46 | 1.19 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.298 | 0.094 | 1.23 | 4.56 | 1.00 | 3.17 | 0.22 | 0.27 | 0.22 | 0.70 |
| fib | 0.316 | 0.241 | 0.030 | 0.339 | 0.060 | 1.31 | 10.71 | 0.93 | 5.31 | 0.09 | 0.12 | 0.09 | 0.50 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.288 | 0.118 | 1.25 | 2.72 | 1.02 | 2.47 | 0.37 | 0.46 | 0.37 | 0.91 |
| json | 0.301 | 0.269 | 0.185 | 0.204 | 0.143 | 1.12 | 1.63 | 1.47 | 2.11 | 0.61 | 0.69 | 0.91 | 1.30 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.280 | 0.044 | 1.69 | 9.05 | 1.11 | 7.07 | 0.11 | 0.19 | 0.12 | 0.78 |
| nbody | 0.304 | 0.183 | 0.025 | 0.280 | 0.053 | 1.66 | 12.34 | 1.09 | 5.69 | 0.08 | 0.13 | 0.09 | 0.46 |
| richards | 0.314 | 0.218 | 0.045 | 0.305 | 0.090~ | 1.44 | 7.06 | 1.03 | 3.48 | 0.14 | 0.20 | 0.15 | 0.49 |
| sieve | 0.301 | 0.280 | 0.103 | 0.266 | 0.123 | 1.07 | 2.92 | 1.13 | 2.45 | 0.34 | 0.37 | 0.39 | 0.84 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.442 | 0.042~ | 1.32 | 24.79 | 1.00 | 10.50 | 0.04 | 0.05 | 0.04 | 0.42 |
| strings | 0.296 | 0.201 | 0.121 | 0.158 | 0.095 | 1.47 | 2.44 | 1.87 | 3.10 | 0.41 | 0.60 | 0.77 | 1.27 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.17** | **3.81** | **0.20** | **0.28** | **0.24** | **0.78** |

Times are the MIN wall-clock seconds of 3 runs (every run's output verified). 'x vs B' = B_time / engine_time (>1 means faster than B). '~' = noisy (stddev > 5% of median).

`*` = not measured in this run: numbers reused from m0-baseline (bench/results/<label>.tsv).
