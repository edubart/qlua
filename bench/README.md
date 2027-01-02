# Benchmarks

756 checked workloads for LuaJato, stock Lua 5.5 and LuaJIT, and the tools to compare two builds with them. If you are optimizing the JIT, start with [AGENTS.md](AGENTS.md).

```bash
x=bench/experiment.sh
"$x" find iteration                         # cases by name
"$x" check ./lua                            # right answers, no timing
"$x" count BASE ./lua runtime/iteration     # instructions of two builds
"$x" compare BASE ./lua runtime/iteration   # time of two builds, with intervals
"$x" full BASE ./lua                        # time of all cases
"$x" full ./lua                             # LuaJato, stock Lua and LuaJIT, with an HTML report
bench/lengths.sh BASE ./lua                 # whole processes, short and long
bench/profile.sh ./lua runtime/iteration    # where the time goes
```

| Command | What it does without targets | On 4 cloud CPUs |
|:--|:--|--:|
| `check A` | every training case, called twice | 2 s |
| `count A [B]` | one training case per area, first call and three batches | 7 s per build, a second time 0 s |
| `count A [B] --whole` | every training case | 50 s per build |
| `quick A B` | one training case per area, 3 pairs | 3 s |
| `compare A B TARGET...` | 16 pairs, simultaneous 95% intervals, ±5% of CPU time allowed | 1 to 2 s per 5 cases |
| `full A B` | all cases, 3 pairs, then 16 fresh pairs for those that moved by over 5%, with 95% intervals for each alone | 1 to 3 min |
| `full A` | all cases on three engines, 3 rounds, HTML report | 2 min |
| `lengths.sh A B` | training cases as whole processes, from start to exit: one call, and as many as take stock Lua 10 and 30 ms, 5 runs | 50 s |
| `lengths.sh heavy A B` | the five programs of `heavy/`, about 9 s each with stock Lua, 6 runs | 90 s |

- A **target** is a category (`stdlib`), an area (`stdlib/strings`) or a case (`stdlib/strings/reverse`). `--grep TEXT` takes all cases whose source contains TEXT.
- **Splits**: `train` (532 cases) is the default everywhere but in `full`. `--split holdout` (106) shows whether a change carries over. `evaluation` (118) stays unread by whoever optimizes ([why](METHODOLOGY.md#splits)).
- Every run keeps its data in `bench/.build/experiments/`, or in `--out NEW_DIR`. `--keep` with `quick` or `compare` saves both builds and a script that repeats the run.

## What it needs

Linux, Bash, GCC, GNU tools, `flock`, `setarch` and `taskset`. The scripts run on stock Lua, which they build once (`build-stock.sh`). `LUAJIT` names LuaJIT if it is not in the PATH.

`count` uses the CPU's instruction counter. Where there is none, as in most cloud machines, it runs the cases in QEMU: `BENCH_QEMU` names a `qemu-x86_64` of version 9.2 or later with plugins. Counts of the two kinds are kept apart.

## How runs are made to repeat

- **Same seed for both builds.** Lua makes its hash seed from the time and an address. The seed decides where keys lie and so what the JIT compiles; `dhrystone_records` takes 88 or 200 million instructions by the seed alone. `probe/shim.c` sets the time, address randomization is off, and each pair of processes has its own seed.
- **Clock without frequency.** The same shim times a fixed chain of multiplications around every batch and scales the time with it, since a cloud CPU may change its speed by a fifth between two runs.
- With both, two runs of one binary over 753 cases with 3 pairs differ by over 10% in 17 cases; without, in 163.
- **Equal work.** Both builds make the same number of calls. The answers are checked on every call.
- **Cores.** A timing has its physical cores for itself among all scripts of this repository and user (`tools/cores.sh`).

## The numbers in the README

Geometric means over the cases, with a 95% interval that says how much they depend on the choice of cases. `experiment.sh full ./lua` repeats the measurement.

- **Cases:** LuaJIT can run 656 of the 756, and 104 of the 118 in `evaluation`. The others use what came with Lua 5.3 to 5.5.
- **Time:** CPU time of short runs, with some of the compiling in it.
- **Against LuaJIT**, 504 of the 656 are faster and 152 slower, 119 of these by more than 10%. The worst is 5 times slower; in `evaluation`, 2.4 times.
- **Against stock Lua**, 3 of the 756 are slower, by 7% at most. In runs of a second none of the 532 in `train` is.
- **Machine:** a shared virtual machine (Intel Xeon at 2.1 GHz, 4 CPUs). Other processors give other ratios.
- **Builds:** all by GCC 16.2: a plain `make` for LuaJato, stock Lua's own makefile with `-O2`, and LuaJIT 2.1.

## Reference

[Other languages](languages/README.md) · [Lower-level commands, adding a case](GUIDE.md) · [Statistics of pairs](paired/README.md) · [Hardware counters and memory](metrics/README.md) · [Opcode profiles](diversity/README.md) · [Methodology](METHODOLOGY.md) · [Catalog](CATALOG.md) · [Licenses](licenses/)

`tools/test.sh [LUA [SOURCES]]` tests the scripts themselves (LUA and SOURCES as absolute paths).
