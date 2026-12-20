## Benchmark results: m2-tier1

commit 1be67e40 (dirty) · Intel(R) Core(TM) i9-14900K · cpu 2 pinned · governor performance / epp performance · 2026-12-20T19:29:18-03:00

| bench | stock (s)* | luajit-joff (s)* | luajit (s)* | qlua-interp (s) | qlua-jit (s) | luajit-joff x vs stock | luajit x vs stock | qlua-interp x vs stock | qlua-jit x vs stock | stock x vs luajit | luajit-joff x vs luajit | qlua-interp x vs luajit | qlua-jit x vs luajit |
|:---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| binarytrees | 0.389 | 0.238 | 0.153 | 0.390 | 0.277 | 1.64 | 2.53 | 1.00 | 1.40 | 0.39 | 0.65 | 0.39 | 0.55 |
| closures | 0.301 | 0.198 | 0.125 | 0.278 | 0.158 | 1.52 | 2.42 | 1.08 | 1.90 | 0.41 | 0.63 | 0.45 | 0.79 |
| fannkuch | 0.299 | 0.243 | 0.065 | 0.349 | 0.141 | 1.23 | 4.56 | 0.85 | 2.12 | 0.22 | 0.27 | 0.19 | 0.47 |
| fib | 0.316 | 0.241 | 0.030 | 0.313 | 0.111 | 1.31 | 10.71 | 1.01 | 2.85 | 0.09 | 0.12 | 0.09 | 0.27 |
| heapsort | 0.292 | 0.234 | 0.107 | 0.339 | 0.159 | 1.25 | 2.72 | 0.86 | 1.84 | 0.37 | 0.46 | 0.32 | 0.68 |
| json | 0.301 | 0.269 | 0.185 | 0.318 | 0.275 | 1.12 | 1.63 | 0.95 | 1.09 | 0.61 | 0.69 | 0.58 | 0.67 |
| mandelbrot | 0.310 | 0.183 | 0.034 | 0.307 | 0.131 | 1.69 | 9.05 | 1.01 | 2.36 | 0.11 | 0.19 | 0.11 | 0.26 |
| nbody | 0.304 | 0.183 | 0.025 | 0.308 | 0.236 | 1.66 | 12.34 | 0.99 | 1.29 | 0.08 | 0.13 | 0.08 | 0.10 |
| richards | 0.314 | 0.218 | 0.045 | 0.316 | 0.230~ | 1.44 | 7.06 | 1.00 | 1.37 | 0.14 | 0.20 | 0.14 | 0.19 |
| sieve | 0.301 | 0.280 | 0.103 | 0.302 | 0.190 | 1.07 | 2.92 | 1.00 | 1.59 | 0.34 | 0.37 | 0.34 | 0.54 |
| spectralnorm | 0.443 | 0.335 | 0.018 | 0.450 | 0.161 | 1.32 | 24.79 | 0.98 | 2.74 | 0.04 | 0.05 | 0.04 | 0.11 |
| strings | 0.296 | 0.201 | 0.121 | 0.296 | 0.254 | 1.47 | 2.44 | 1.00 | 1.16 | 0.41 | 0.60 | 0.41 | 0.48 |
| **geomean** |  |  |  |  |  | **1.38** | **4.88** | **0.97** | **1.72** | **0.20** | **0.28** | **0.20** | **0.35** |

Times are the MIN wall-clock seconds of 3 runs (every run's output verified). 'x vs B' = B_time / engine_time (>1 means faster than B). '~' = noisy (stddev > 5% of median).

`*` = not measured in this run: numbers reused from m0-baseline (bench/results/<label>.tsv).
