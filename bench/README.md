# Benchmarks

Programs that compare qlua with stock Lua 5.5 and LuaJIT 2.1, a runner made to be used constantly, and a profiler.

## Suites

| suite | files | what |
|:---|:---|:---|
| `core` | `bench/*.lua` | the original twelve |
| `ext` | `bench/held/*.lua` | twenty-one more, of many kinds |
| `fresh` | `bench/fresh/*.lua` | ten ordinary programs by an author who had not seen the JIT; may be studied |
| `sealed` | `bench/sealed/*.lua` | the other ten of that set |
| `validation` | `bench/validation/*.lua` | eleven, held out |

**Nobody opens, profiles or tunes against `sealed` and `validation`.** Only their times and whether their output is right are looked at. A gain on the other suites that does not show there is overfitting.

The default is `core` + `ext`; `--suite all` adds `validation`; `fresh` and `sealed` run only when named.

## Use

```sh
bench/build-engines.sh                 # stock Lua, in bench/.build/lua-stock
bench/run.sh --check                   # do all engines print the same?
bench/run.sh --label ref               # time all engines
bench/run.sh --engines qlua-jit --reuse ref --label wip    # only one, the rest from 'ref'
bench/run.sh --compare ref wip
bench/run.sh fib nbody                 # some programs; fib:30 passes 30 as its size
bench/quick.sh A B                     # two lua binaries on core + ext
bench/loops.sh A B                     # two lua binaries on small loops
bench/profile.sh                       # where the cycles go, by category and opcode
bench/run.sh --suite all --jobs 2 --metric wall --label current   # the table of JIT_REPORT.md
```

- `run.sh` pins each program to its own P-core and runs the engines in turn, `--runs` times (3). It keeps the least time of each and checks that every output is the same. Results go to `bench/results/LABEL.{tsv,md}`.
- The metric is user-mode cycles, which other load hardly disturbs. Compare cycles of one engine before and after a change. Compare engines by wall time: cycles leave out the kernel, where LuaJIT spends much of `sieve`.
- `loops.sh` runs short loops in ordinary styles (`bench/lib/loops.lua`). Any removal in tier 2 must pass it: pieces that made no difference on 42 programs were worth a factor of two there.
- Engines are lines `name=command` in `engines.conf`.
- The scripts hold a lock on the P-cores (`bench/lib/cpulock.sh`, waiting at most `CPULOCK_WAIT` seconds). Tests use the E-cores and need none.
- Cycles need `perf_event_paranoid` <= 2; `profile.sh` needs `perf`.

## Noise

- Below 2% on one program is noise, below 5% for `richards`, `nbody`, `eventsim` and `rbtree`: stock Lua draws a new string-hash seed in every process. A geomean that moves by 1% is real.
- LuaJIT varies by 2-6% per process, on `exprparser` by much more.
- If cycles change and instructions do not, suspect code placement. Repeat with another layout before believing it.

## A new program

1. Runs as `<engine> file.lua [N]`; the default N takes stock Lua 0.3 to 0.45 s.
2. Runs unchanged on Lua 5.5 and LuaJIT: Lua 5.1 syntax, integers below 2^53, numbers printed with `string.format`.
3. Is deterministic: no time, no `math.random`, nothing that depends on the order of `pairs`.
4. Prints one line, a checksum of all its work.
5. Is ordinary Lua of 40 to 200 lines without `require`, and uses less than 500 MB.
