#!/usr/bin/env python3
"""update-numbers.py DATA_DIR: puts a measurement into the pages of site/.

DATA_DIR has short-cases.tsv, short-summary.json, long-summary.json and languages.json (from bench/languages).
Writes the text of every <span data-n="[long.]GROUP.ENGINE[.FIELD]"> and the charts between <!-- NAME --> and <!-- /NAME -->.
The pages read by scrolling only, without a script. With a mouse, hover.js names the benchmarks of the charts from site/cases.js, which this writes, too."""
import csv, json, math, pathlib, re, sys

src, site = pathlib.Path(sys.argv[1]), pathlib.Path(__file__).parent / "site"
summary = {k: json.load(open(src / f"{k}-summary.json"))["groups"] for k in ("short", "long")}
num = lambda s: float(s) if s not in ("", "-", None) else None
cases = [(r["case"], num(r["stock_ratio"]), num(r["luajit_ratio"])) for r in csv.DictReader(open(src / "short-cases.tsv"), delimiter="\t")]
ratios = {"stock": sorted(c[1] for c in cases if c[1]), "luajit": sorted(c[2] for c in cases if c[2])}

def text(key, digits):
    kind = "short"
    if key.startswith("long."): kind, key = "long", key[5:]
    group, engine, field = (key.split(".") + ["speed"])[:3]
    # of all short runs: how many times as fast the other is at most, and in how many cases it is at least twice as fast
    if field == "worst": v = 1 / ratios[engine][0]
    elif field == "twice": v = sum(r <= 0.5 for r in ratios[engine])
    else: v = summary[kind][group][engine][field]
    return f"{v:.{digits}f}" if isinstance(v, float) else str(v)

def both(group, only):
    """LuaJIT and LuaJato against stock Lua, as means over the cases of a group that all three can run."""
    g = summary["short"][group]
    out55 = [math.log(c[1]) for c in cases if only(c) and c[2] is None]  # LuaJIT cannot run these
    n = g["stock"]["cases"] - len(out55)
    if n != g["luajit"]["cases"]: sys.exit(f"{group}: {n} cases, but {g['luajit']['cases']} with LuaJIT")
    ours = math.exp((math.log(g["stock"]["speed"]) * g["stock"]["cases"] - sum(out55)) / n)
    return n, ours / g["luajit"]["speed"], ours
def rows(groups):
    """groups: (name, LuaJIT, LuaJato), as times the speed of stock Lua"""
    full = max(max(g[1:]) for g in groups)
    bar = lambda cls, who, v: f'<div>{who}<i class="{cls}" style="--v:{v / full:.4f}">{v:.1f}×</i></div>'
    return '<ul class="speeds">\n' + "".join(f'<li>{name}{bar("st", "stock Lua", 1)}{bar("lj", "LuaJIT", lj)}{bar("us", "LuaJato", us)}</li>\n'
        for name, lj, us in groups) + "</ul>"
def all_cases():
    n, lj, us = both("all", lambda c: True)
    return rows([(f"{n} benchmarks", lj, us)])
def kinds():
    names = {"stdlib": "standard library", "runtime": "calls, objects and closures", "classic": "classic benchmarks", "languages": "interpreters and parsers"}
    out = []
    for k, g in summary["short"].items():
        if k not in ("all", "train", "holdout", "evaluation") and g["luajit"] and g["luajit"]["cases"] >= 5:
            n, lj, us = both(k, lambda c: c[0].startswith(k + "/"))
            out.append((f'{names.get(k, k)} <span class="dim">{n}</span>', lj, us))
    return rows(sorted(out, key=lambda r: -r[2]))

lo, hi = 1 / 6, max(r[-1] for r in ratios.values()) * 1.1
y = lambda v: 100 * (1 - math.log(v / lo) / math.log(hi / lo))
def ordered(engine):
    """One bar for each case, from the worst to the best, on a log scale that both charts share."""
    rs = ratios[engine]; w = 1000 / len(rs); lost = sum(r < 1 for r in rs)
    def area(part, first):
        d = f"M{first * w:.1f} {y(1):.2f}" + "".join(f"V{y(r):.2f}H{(first + k + 1) * w:.1f}" for k, r in enumerate(part)) + f"V{y(1):.2f}Z"
        return d
    lines = "".join(f'<b{" class=one" if v == 1 else ""} style="top:{y(v):.2f}%">{v:g}×</b>' for v in (0.2, 1, 5, 20, 100, 500) if lo < v < hi)
    return (f'<div class="sorted" data-at="{1 + list(ratios).index(engine)}">{lines}<svg viewBox="0 0 1000 100" preserveAspectRatio="none" role="img" aria-label="LuaJato is faster in {len(rs) - lost} and slower in {lost} of {len(rs)} benchmarks">'
            f'<path class="us" d="{area(rs[lost:], lost)}"/><path class="lj" d="{area(rs[:lost], 0)}"/></svg></div>')
langs = json.load(open(src / "languages.json"))
mean = langs["geomean_times_c"]
def languages():
    """The mean time of each engine, as a multiple of C's."""
    full = max(mean.values())
    cls = {"luajato": "us", "luajit": "lj"}
    return '<ul class="speeds langs">\n<li>' + "".join(f'<div>{"stock " if e == "lua" else ""}{langs["engines"][e]}<i class="{cls.get(e, "st")}" style="--v:{v / full:.4f}">{v:.1f}×</i></div>'
        for e, v in sorted(mean.items(), key=lambda m: m[1])) + "</li>\n</ul>"
def programs():
    """The same for each program. Narrow screens leave the columns of class w out."""
    names = {"luajato": "LuaJato", "node": "Node.js", "luajit": "LuaJIT", "pypy": "PyPy", "ruby": "Ruby", "lua": "Lua", "cpython-jit": "CPython JIT", "cpython": "CPython"}
    cell = lambda tag, e, text: f'<{tag}{" class=w" if e in ("lua", "cpython-jit", "cpython") else ""}>{text}</{tag}>'
    show = lambda v: f"{v:.0f}" if v >= 99.5 else f"{v:.1f}"
    row = lambda name, get: f"<tr><th>{name}</th>" + "".join(cell("td", e, get(e)) for e in names) + "</tr>\n"
    return ('<table class="times">\n<thead>' + row("", names.get).replace("td", "th").strip() + "</thead>\n<tbody>\n"
        + "".join(row(p, lambda e: show(langs["times_c"][p][e])) for p in langs["programs"]) + "</tbody>\n</table>")
charts = {"LANGUAGES": languages, "PROGRAMS": programs, "ALL": all_cases, "KINDS": kinds, "STOCK": lambda: ordered("stock"), "LUAJIT": lambda: ordered("luajit")}

for page in site.glob("*.html"):
    old = page.read_text()
    new = re.sub(r'(<(\w+) data-n="([^"]+)"(?: data-d="(\d)")?>)[^<]*(?=</\2>)', lambda m: m[1] + text(m[3], int(m[4] or 2)), old)
    new = re.sub(r"(<!-- ([A-Z]+) -->).*?(?=<!-- /\2 -->)", lambda m: m[1] + "\n" + charts[m[2]]() + "\n", new, flags=re.S)
    if new != old: page.write_text(new); print("changed", page.name)

named = []
for r in csv.DictReader(open(src / "short-cases.tsv"), delimiter="\t"):
    name = "" if re.fullmatch(r"evaluation \d+", r["case"]) else r["case"]
    if name and r["split"] == "evaluation": sys.exit("the evaluation cases must not have names here")
    named.append([name, num(r["stock_ratio"]), num(r["luajit_ratio"])])
(site / "cases.js").write_text("const CASES = [\n" + ",\n".join(json.dumps(c, separators=(",", ":")) for c in named) + "];\n")
