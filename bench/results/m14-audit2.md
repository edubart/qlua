## Benchmark results: m14-audit2

commit 30a7c1bf · Intel(R) Core(TM) i9-14900K · cpu 2 pinned · governor performance / epp performance · 2026-12-20T22:31:48-03:00

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.446 | 0.242 | 1.64 | 2.53 | 0.87 | 1.61 | 0.39 | 0.65 | 0.34 | 0.63 |
| closures | 0.301 | 0.198 | 0.125 | 0.490 | 0.135~ | 1.52 | 2.42 | 0.61 | 2.23 | 0.41 | 0.63 | 0.25 | 0.92 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.300 | 0.092 | 1.23 | 4.56 | 1.00 | 3.25 | 0.22 | 0.27 | 0.22 | 0.71 |
| fib | 0.316 | 0.241 | 0.030 | 0.288 | 0.058 | 1.31 | 10.71 | 1.10 | 5.43 | 0.09 | 0.12 | 0.10 | 0.51 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.272 | 0.116 | 1.25 | 2.72 | 1.07 | 2.53 | 0.37 | 0.46 | 0.39 | 0.93 |
| json | 0.301 | 0.269 | 0.185 | 0.201 | 0.139 | 1.12 | 1.63 | 1.50 | 2.16 | 0.61 | 0.69 | 0.92 | 1.33 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.298 | 0.043 | 1.69 | 9.05 | 1.04 | 7.22 | 0.11 | 0.19 | 0.11 | 0.80 |
| nbody | 0.304 | 0.183 | 0.025 | 0.291 | 0.054 | 1.66 | 12.34 | 1.05 | 5.68 | 0.08 | 0.13 | 0.08 | 0.46 |
| richards | 0.314 | 0.218 | 0.045 | 0.305 | 0.090~ | 1.44 | 7.06 | 1.03 | 3.50 | 0.14 | 0.20 | 0.15 | 0.50 |
| sieve | 0.301 | 0.280 | 0.103 | 0.271 | 0.124 | 1.07 | 2.92 | 1.11 | 2.42 | 0.34 | 0.37 | 0.38 | 0.83 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.443 | 0.042 | 1.32 | 24.79 | 1.00 | 10.44 | 0.04 | 0.05 | 0.04 | 0.42 |
| strings | 0.296 | 0.201 | 0.121 | 0.160 | 0.096 | 1.47 | 2.44 | 1.84 | 3.09 | 0.41 | 0.60 | 0.76 | 1.27 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **1.07** | **3.54** | **0.20** | **0.28** | **0.22** | **0.72** |

Times are the MIN wall-clock seconds of 5 runs (every run's output verified). 'x vs B' = B_time / engine_time (>1 means faster than B). '~' = noisy (stddev > 5% of median).

`*` = not measured in this run: numbers reused from m0-baseline (bench/results/<label>.tsv).
