## Benchmark results: m10-perf-round5

commit 8596feae · Intel(R) Core(TM) i9-14900K · cpu 2 pinned · governor performance / epp performance · 2026-12-20T21:03:34-03:00

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.262 | 0.127 | 1.64 | 2.53 | 1.49 | 3.06 | 0.39 | 0.65 | 0.59 | 1.21 |
| closures | 0.301 | 0.198 | 0.125 | 0.278 | 0.112 | 1.52 | 2.42 | 1.08 | 2.68 | 0.41 | 0.63 | 0.45 | 1.11 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.301 | 0.091 | 1.23 | 4.56 | 0.99 | 3.27 | 0.22 | 0.27 | 0.22 | 0.72 |
| fib | 0.316 | 0.241 | 0.030 | 0.336 | 0.086 | 1.31 | 10.71 | 0.94 | 3.69 | 0.09 | 0.12 | 0.09 | 0.34 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.282 | 0.122 | 1.25 | 2.72 | 1.04 | 2.39 | 0.37 | 0.46 | 0.38 | 0.88 |
| json | 0.301 | 0.269 | 0.185 | 0.199 | 0.138 | 1.12 | 1.63 | 1.52 | 2.18 | 0.61 | 0.69 | 0.93 | 1.34 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.280 | 0.043 | 1.69 | 9.05 | 1.11 | 7.23 | 0.11 | 0.19 | 0.12 | 0.80 |
| nbody | 0.304 | 0.183 | 0.025 | 0.278 | 0.106 | 1.66 | 12.34 | 1.09 | 2.87 | 0.08 | 0.13 | 0.09 | 0.23 |
| richards | 0.314 | 0.218 | 0.045 | 0.325 | 0.090~ | 1.44 | 7.06 | 0.97 | 3.50 | 0.14 | 0.20 | 0.14 | 0.50 |
| sieve | 0.301 | 0.280 | 0.103 | 0.275 | 0.138 | 1.07 | 2.92 | 1.09 | 2.19 | 0.34 | 0.37 | 0.37 | 0.75 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.448 | 0.052 | 1.32 | 24.79 | 0.99 | 8.44 | 0.04 | 0.05 | 0.04 | 0.34 |
| strings | 0.296 | 0.201 | 0.121 | 0.161 | 0.099 | 1.47 | 2.44 | 1.83 | 2.98 | 0.41 | 0.60 | 0.75 | 1.22 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.15** | **3.36** | **0.20** | **0.28** | **0.24** | **0.69** |

Times are the MIN wall-clock seconds of 3 runs (every run's output verified). 'x vs B' = B_time / engine_time (>1 means faster than B). '~' = noisy (stddev > 5% of median).

`*` = not measured in this run: numbers reused from m0-baseline (bench/results/<label>.tsv).
