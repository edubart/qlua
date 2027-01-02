#!/usr/bin/env python3
"""Time the ten programs in every language. See README.md.

usage: run.py [--rounds N] [--out FILE.tsv] [--only NAME,...] [--engines NAME,...] [--small]

Each run is a whole process, from its start to its end, so starting up and compiling count.
Rounds go through all engines in turn. The output of every run has to equal that of C.
"""
import argparse
import hashlib
import math
import os
import shlex
import statistics
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))

# name: (variable that replaces the command, command, ending of the source, command for the version)
ENGINES = {
    "c": ("CC", "gcc", "c", "--version"),
    "luajato": ("LUAJATO", ROOT + "/lua", "lua", "-v"),
    "lua": ("LUA", ROOT + "/bench/.build/lua-stock", "lua", "-v"),
    "luajit": ("LUAJIT", "luajit", "lua", "-v"),
    "node": ("NODE", "node", "js", "--version"),
    "pypy": ("PYPY", "pypy3", "py", "--version"),
    "cpython": ("CPYTHON", "env PYTHON_JIT=0 python3", "py", "--version"),
    "cpython-jit": ("CPYTHON_JIT", "env PYTHON_JIT=1 python3", "py", "--version"),
    "ruby": ("RUBY", "ruby --yjit", "rb", "--version"),
}

# name: (size that is timed, size for a quick check)
PROGRAMS = {
    "binary-trees": (17, 8),
    "fannkuch-redux": (10, 7),
    "fasta": (2500000, 1000),
    "k-nucleotide": (1000000, 1000),  # size of the fasta output that it reads
    "mandelbrot": (2000, 100),
    "n-body": (3000000, 1000),
    "spectral-norm": (2000, 50),
    "fib": (40, 15),
    "sieve": (11, 3),
    "richards": (200, 1),
}


def main():
    parser = argparse.ArgumentParser(usage=__doc__.split("\n\n")[1][7:])
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--out")
    parser.add_argument("--only", default=",".join(PROGRAMS))
    parser.add_argument("--engines", default=",".join(ENGINES))
    parser.add_argument("--small", action="store_true")
    args = parser.parse_args()
    programs = args.only.split(",")
    engines = ["c"] + [e for e in args.engines.split(",") if e != "c"]
    commands = {e: shlex.split(os.environ.get(ENGINES[e][0], ENGINES[e][1])) for e in engines}

    for e in engines:
        p = subprocess.run(commands[e] + [ENGINES[e][3]], capture_output=True, text=True, check=True)
        print("#", e, "\t", (p.stdout or p.stderr).splitlines()[0])

    with tempfile.TemporaryDirectory() as tmp:
        def command(engine, program):
            ending = ENGINES[engine][2]
            if engine == "c":
                return [f"{tmp}/{program}"]
            return commands[engine] + [f"{HERE}/{program}/{program}.{ending}"]

        def run(engine, program, size, source=os.devnull, result=f"{tmp}/out"):
            argv = command(engine, program) + [str(size)]
            with open(source, "rb") as stdin, open(result, "wb") as stdout:
                before = os.times()
                start = time.perf_counter()
                subprocess.run(argv, stdin=stdin, stdout=stdout, check=True)
                wall = time.perf_counter() - start
                after = os.times()
            cpu = after.children_user + after.children_system - before.children_user - before.children_system
            with open(result, "rb") as f:
                return wall, cpu, hashlib.sha256(f.read()).hexdigest()

        for program in {*programs, "fasta"}:
            subprocess.run(commands["c"] + ["-O2", "-o", f"{tmp}/{program}", f"{HERE}/{program}/{program}.c", "-lm"],
                           check=True)

        times = {(p, e): [] for p in programs for e in engines}
        rows = []
        for program in programs:
            size = PROGRAMS[program][args.small]
            source = os.devnull
            if program == "k-nucleotide":
                source = f"{tmp}/sequence"
                run("c", "fasta", size, result=source)
            want = None
            for round_ in range(args.rounds):
                for engine in engines:
                    wall, cpu, digest = run(engine, program, size, source)
                    want = want or digest
                    if digest != want:
                        sys.exit(f"{engine} gives another output than C in {program}")
                    times[program, engine].append(wall)
                    rows.append(f"{program}\t{size}\t{engine}\t{round_}\t{wall:.4f}\t{cpu:.2f}\n")
            print(program.ljust(15), *(f"{e} {statistics.median(times[program, e]):.3f}" for e in engines), flush=True)

        if args.out:
            with open(args.out, "w") as f:
                f.write("program\tsize\tengine\tround\tseconds\tcpu_seconds\n")
                f.writelines(rows)

        print("\nMedian time, C = 1\n")
        print(" " * 15, *(e.rjust(8) for e in engines))
        ratios = {e: [] for e in engines}
        for program in programs:
            base = statistics.median(times[program, "c"])
            for e in engines:
                ratios[e].append(statistics.median(times[program, e]) / base)
            print(program.ljust(15), *(f"{ratios[e][-1]:8.2f}" for e in engines))
        print("geometric mean ", *(f"{math.exp(statistics.fmean(map(math.log, ratios[e]))):8.2f}" for e in engines))


main()
