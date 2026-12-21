-- Helper for bench/run.sh (run with bench/.build/lua-stock).
--
--   report.lua rows RAW ORDER RUNS [REF.tsv]  -> TSV column header + rows
--   report.lua outputs REF.tsv                -> 'suite bench hash output' lines
--   report.lua md RESULTS.tsv                 -> markdown tables on stdout
--   report.lua compare A.tsv B.tsv            -> markdown speedup tables
--   report.lua value RESULTS.tsv              -> 'suite bench engine value' lines
--   report.lua quick RESULTS.tsv A B          -> change from engine A to B (quick.sh)
--
-- RAW: one line per measured (bench, engine), tab-separated:
--   bench engine hash output times_us suite cycles instructions
-- (times/cycles/instructions: space-separated, one per run; 'NA' if not
-- measured). ORDER: comma-separated engine names (engines.conf order).
-- REF: results of an earlier run; its rows for engines not in RAW are copied
-- ('src' column = the label they come from) after checking that every
-- benchmark's file hash and output line are unchanged.
--
-- TSV format: '# key: value' header lines, then a column header line, then
-- one row per (bench, engine) with the columns in COLS. Files written before
-- suites existed have no 'suite' column: their rows are suite 'core'.
-- A benchmark is identified by 'suite/bench'.

local COLS = { "bench", "engine", "min_s", "median_s", "stddev_s", "runs",
  "src", "hash", "output", "times_s", "suite", "min_mcyc", "median_mcyc",
  "stddev_mcyc", "minstr", "mcyc_s" }
local NOISE = 0.05 -- stddev/median above this marks a cell as noisy ('~')
local QUICK_CYC = 0.02 -- quick: smallest change of cycles that gets a mark

local function die(msg)
  io.stderr:write("report.lua: ", msg, "\n")
  os.exit(1)
end

local function split(s, sep)
  local out = {}
  for field in (s .. sep):gmatch("(.-)" .. sep) do out[#out + 1] = field end
  return out
end

local function readlines(path)
  local f, err = io.open(path, "r")
  if not f then die(err) end
  local lines = {}
  for l in f:lines() do lines[#lines + 1] = l end
  f:close()
  return lines
end

-- parse a results TSV. r.benches: keys 'suite/bench' in file order;
-- r.suites: suite names in order; r.cell[key .. '\0' .. engine]
local function load(path)
  local r = { meta = {}, benches = {}, engines = {}, suites = {}, cell = {},
    path = path, bsuite = {}, bname = {} }
  local seenb, seene, seens, header = {}, {}, {}, nil
  for _, l in ipairs(readlines(path)) do
    if l:sub(1, 1) == "#" then
      local k, v = l:match("^#%s*([%w_]+):%s*(.*)$")
      if k then r.meta[k] = v end
    elseif l ~= "" then
      local f = split(l, "\t")
      if not header then
        header = {}
        for i, h in ipairs(f) do header[h] = i end
        for _, need in ipairs({ "bench", "engine", "min_s", "median_s", "stddev_s" }) do
          if not header[need] then die(path .. ": missing column " .. need) end
        end
        r.header = header
      else
        local c = {}
        for h, i in pairs(header) do c[h] = f[i] end
        if c.suite == nil or c.suite == "" then c.suite = "core" end
        local key, e = c.suite .. "/" .. c.bench, c.engine
        if not seens[c.suite] then seens[c.suite] = true; r.suites[#r.suites + 1] = c.suite end
        if not seenb[key] then
          seenb[key] = true; r.benches[#r.benches + 1] = key
          r.bsuite[key] = c.suite; r.bname[key] = c.bench
        end
        if not seene[e] then seene[e] = true; r.engines[#r.engines + 1] = e end
        c.min = tonumber(c.min_s)
        c.median = tonumber(c.median_s)
        c.stddev = tonumber(c.stddev_s) or 0
        c.noisy = c.median and c.median > 0 and c.stddev / c.median > NOISE
        c.mcyc = tonumber(c.min_mcyc)
        local cmed, csd = tonumber(c.median_mcyc), tonumber(c.stddev_mcyc) or 0
        c.cnoisy = cmed and cmed > 0 and csd / cmed > NOISE
        c.reused = c.src and c.src ~= "-" and c.src ~= "" and c.src or nil
        r.cell[key .. "\0" .. e] = c
      end
    end
  end
  r.label = r.meta.label or path
  return r
end

local function stats(ts)
  table.sort(ts)
  local n = #ts
  local med = n % 2 == 1 and ts[(n + 1) / 2] or (ts[n / 2] + ts[n / 2 + 1]) / 2
  local mean = 0
  for _, t in ipairs(ts) do mean = mean + t end
  mean = mean / n
  local var = 0
  for _, t in ipairs(ts) do var = var + (t - mean) ^ 2 end
  return ts[1], med, n > 1 and math.sqrt(var / (n - 1)) or 0
end

local function rows(rawpath, order, runs, refpath)
  local benches, cells, measured = {}, {}, {}
  for _, l in ipairs(readlines(rawpath)) do
    local f = split(l, "\t")
    local b, e, suite = f[1], f[2], f[6] or "core"
    local key = suite .. "/" .. b
    if not cells[key] then cells[key] = {}; benches[#benches + 1] = key end
    measured[e] = true
    local ts, shown = {}, {}
    for t in f[5]:gmatch("%d+") do ts[#ts + 1] = tonumber(t) / 1e6 end
    for i, t in ipairs(ts) do shown[i] = string.format("%.4f", t) end
    local mn, med, sd = stats(ts)
    local row = {
      bench = b, engine = e, min_s = string.format("%.6f", mn),
      median_s = string.format("%.6f", med), stddev_s = string.format("%.6f", sd),
      runs = runs, src = "-", hash = f[3], output = f[4],
      times_s = table.concat(shown, ","), suite = suite,
      min_mcyc = "NA", median_mcyc = "NA", stddev_mcyc = "NA", minstr = "NA", mcyc_s = "NA",
    }
    local cs, cshown, is = {}, {}, {}
    for t in (f[7] or ""):gmatch("%S+") do cs[#cs + 1] = tonumber(t) end
    for t in (f[8] or ""):gmatch("%S+") do is[#is + 1] = tonumber(t) end
    local complete = #cs == #ts and #cs > 0
    for _, x in ipairs(cs) do if not x then complete = false end end
    if complete then
      local imin, cmin = nil, math.huge
      for i, x in ipairs(cs) do
        cshown[i] = string.format("%.2f", x / 1e6)
        if x < cmin then cmin, imin = x, i end
      end
      local cmn, cmed, csd = stats(cs)
      row.min_mcyc = string.format("%.3f", cmn / 1e6)
      row.median_mcyc = string.format("%.3f", cmed / 1e6)
      row.stddev_mcyc = string.format("%.3f", csd / 1e6)
      row.minstr = is[imin] and string.format("%.3f", is[imin] / 1e6) or "NA"
      row.mcyc_s = table.concat(cshown, ",")
    end
    cells[key][e] = row
  end

  local engines = split(order, ",")
  if refpath then
    local ref = load(refpath)
    if not (ref.header.hash and ref.header.output) then
      die(refpath .. " has no 'hash'/'output' columns (recorded by an older " ..
        "runner?): cannot check it is current, re-record it with a full run")
    end
    local listed = {}
    for _, e in ipairs(engines) do listed[e] = true end
    for _, e in ipairs(ref.engines) do
      if not listed[e] then engines[#engines + 1] = e; listed[e] = true end
    end
    local copied = 0
    for _, key in ipairs(benches) do
      local any = next(cells[key])
      local mine = cells[key][any]
      for _, e in ipairs(ref.engines) do
        local c = ref.cell[key .. "\0" .. e]
        if c and not measured[e] then
          -- run.sh checks this before timing; this is a safety net
          if c.hash ~= mine.hash then
            die(string.format("refusing to reuse %s: benchmark '%s' changed since it " ..
              "was recorded (file hash %s, now %s). Re-record %s with a full run.",
              ref.label, key, tostring(c.hash), mine.hash, ref.label))
          elseif c.output ~= mine.output then
            die(string.format("%s: output MISMATCH with %s: '%s' there, '%s' now",
              key, ref.label, tostring(c.output), mine.output))
          end
          local row = {}
          for _, k in ipairs(COLS) do row[k] = c[k] or "NA" end
          row.suite = c.suite
          row.src = c.reused or ref.label
          cells[key][e] = row
          copied = copied + 1
        end
      end
    end
    if copied == 0 then
      io.stderr:write("report.lua: warning: nothing reused from " .. ref.label .. "\n")
    end
  end

  print(table.concat(COLS, "\t"))
  for _, key in ipairs(benches) do
    for _, e in ipairs(engines) do
      local c = cells[key][e]
      if c then
        local f = {}
        for i, k in ipairs(COLS) do f[i] = tostring(c[k]) end
        print(table.concat(f, "\t"))
      end
    end
  end
end

local function geomean(xs)
  if #xs == 0 then return nil end
  local s = 0
  for _, x in ipairs(xs) do s = s + math.log(x) end
  return math.exp(s / #xs)
end

local function fmtratio(x) return x and string.format("%.2f", x) or "-" end

-- markdown table from rows (first row = header)
local function mdtable(rows)
  local out = {}
  out[1] = "| " .. table.concat(rows[1], " | ") .. " |"
  local sep = { ":---" }
  for i = 2, #rows[1] do sep[i] = "---:" end
  out[2] = "|" .. table.concat(sep, "|") .. "|"
  for i = 2, #rows do out[#out + 1] = "| " .. table.concat(rows[i], " | ") .. " |" end
  return table.concat(out, "\n")
end

-- sorted list of the labels reused cells come from, or nil
local function reused_labels(...)
  local set, list = {}, {}
  for _, r in ipairs({ ... }) do
    for _, c in pairs(r.cell) do
      if c.reused and not set[c.reused] then set[c.reused] = true; list[#list + 1] = c.reused end
    end
  end
  table.sort(list)
  return #list > 0 and table.concat(list, ", ") or nil
end

-- The metric the ratios use: cycles when every given results file has cycle
-- counts in every cell, else wall time. Second result: why not cycles.
local function pickmetric(...)
  local want = false
  for _, r in ipairs({ ... }) do if r.meta.metric == "cycles" then want = true end end
  if not want then return "wall" end
  for _, r in ipairs({ ... }) do
    for _, c in pairs(r.cell) do
      if not c.mcyc then
        return "wall", string.format("cell %s/%s on %s in %s has no cycle count",
          c.suite, c.bench, c.engine, r.label)
      end
    end
  end
  return "cycles"
end

-- value and noise flag of a cell under a metric
local function val(c, metric)
  if metric == "cycles" then return c.mcyc, c.cnoisy end
  return c.min, c.noisy
end

local function md(path)
  local r = load(path)
  local metric, why = pickmetric(r)
  local function get(key, e) return r.cell[key .. "\0" .. e] end
  local has, reused = {}, {}
  for _, e in ipairs(r.engines) do has[e] = true end
  for _, c in pairs(r.cell) do if c.reused then reused[c.engine] = true end end
  local unit = metric == "cycles" and " (Mcyc)" or " (s)"

  -- ratio columns: {label, base, engine}; ratio = base_value / engine_value
  local ratios = {}
  for _, base in ipairs({ "stock", "luajit" }) do
    if has[base] then
      for _, e in ipairs(r.engines) do
        if e ~= base then ratios[#ratios + 1] = { e .. " x vs " .. base, base, e } end
      end
    end
  end

  local m = r.meta
  print(string.format("## Benchmark results: %s", r.label))
  print("")
  print(string.format("commit %s%s · %s · cpu %s pinned%s · governor %s / epp %s · %s",
    m.commit or "?", m.dirty == "yes" and " (dirty)" or "", m.cpu_model or "?",
    m.pinned_cpu or "?", m.jobs and (" · " .. m.jobs .. " jobs") or "",
    m.governor or "?", m.epp or "?", m.date or "?"))

  local all, persuite = {}, {}
  for i = 1, #ratios do all[i] = {} end
  for _, suite in ipairs(r.suites) do
    local header = { suite }
    for _, e in ipairs(r.engines) do header[#header + 1] = e .. unit .. (reused[e] and "*" or "") end
    for _, rc in ipairs(ratios) do header[#header + 1] = rc[1] end
    local rows = { header }
    local acc = {}
    for i = 1, #ratios do acc[i] = {} end
    for _, key in ipairs(r.benches) do
      if r.bsuite[key] == suite then
        local row = { r.bname[key] }
        for _, e in ipairs(r.engines) do
          local c = get(key, e)
          local v, noisy
          if c then v, noisy = val(c, metric) end
          row[#row + 1] = v and (string.format(metric == "cycles" and "%.1f" or "%.3f", v) ..
            (noisy and "~" or "")) or "-"
        end
        for i, rc in ipairs(ratios) do
          local cb, ce = get(key, rc[2]), get(key, rc[3])
          local vb, ve = cb and val(cb, metric), ce and val(ce, metric)
          local x = vb and ve and ve > 0 and vb / ve or nil
          if x then acc[i][#acc[i] + 1] = x; all[i][#all[i] + 1] = x end
          row[#row + 1] = fmtratio(x)
        end
        rows[#rows + 1] = row
      end
    end
    local g = { "**geomean**" }
    for _ = 1, #r.engines do g[#g + 1] = "" end
    persuite[suite] = {}
    for i = 1, #ratios do
      local x = geomean(acc[i])
      persuite[suite][i] = x
      g[#g + 1] = x and ("**" .. fmtratio(x) .. "**") or "-"
    end
    rows[#rows + 1] = g
    print("")
    print(mdtable(rows))
  end

  if #r.suites > 1 and #ratios > 0 then
    local header = { "geomean" }
    for _, rc in ipairs(ratios) do header[#header + 1] = rc[1] end
    local rows = { header }
    for _, suite in ipairs(r.suites) do
      local row = { suite }
      for i = 1, #ratios do row[#row + 1] = fmtratio(persuite[suite][i]) end
      rows[#rows + 1] = row
    end
    local row = { "**all**" }
    for i = 1, #ratios do
      local x = geomean(all[i])
      row[#row + 1] = x and ("**" .. fmtratio(x) .. "**") or "-"
    end
    rows[#rows + 1] = row
    print("")
    print(mdtable(rows))
  end
  print("")
  if metric == "cycles" then
    print(string.format("Values are the MIN user-mode cycles (millions, cycles:u) of %s runs " ..
      "(every run's output verified; wall times are in the TSV). 'x vs B' = B / engine " ..
      "(>1 means faster than B). '~' = noisy (stddev > %d%% of median).", m.runs or "?",
      NOISE * 100))
  else
    print(string.format("Times are the MIN wall-clock seconds of %s runs (every run's output " ..
      "verified). 'x vs B' = B_time / engine_time (>1 means faster than B). " ..
      "'~' = noisy (stddev > %d%% of median).%s", m.runs or "?", NOISE * 100,
      why and (" Wall time because " .. why .. ".") or ""))
  end
  local rl = reused_labels(r)
  if rl then
    print("")
    print("`*` = not measured in this run: numbers reused from " .. rl ..
      " (bench/results/<label>.tsv).")
  end
end

local function compare(pa, pb)
  local a, b = load(pa), load(pb)
  local la, lb = a.label, b.label
  local metric, why = pickmetric(a, b)
  local engines = {}
  local inb = {}
  for _, e in ipairs(b.engines) do inb[e] = true end
  for _, e in ipairs(a.engines) do if inb[e] then engines[#engines + 1] = e end end
  if #engines == 0 then die("no engine in common between " .. pa .. " and " .. pb) end

  local benches, seen, suites, sseen, bsuite, bname = {}, {}, {}, {}, {}, {}
  for _, r in ipairs({ a, b }) do
    for _, x in ipairs(r.benches) do
      if not seen[x] then
        seen[x] = true; benches[#benches + 1] = x
        bsuite[x], bname[x] = r.bsuite[x], r.bname[x]
        if not sseen[bsuite[x]] then sseen[bsuite[x]] = true; suites[#suites + 1] = bsuite[x] end
      end
    end
  end

  print(string.format("## Speedup: %s → %s", la, lb))
  print("")
  print(string.format("%s: commit %s%s, %s", la, a.meta.commit or "?",
    a.meta.dirty == "yes" and " (dirty)" or "", a.meta.date or "?"))
  print(string.format("%s: commit %s%s, %s", lb, b.meta.commit or "?",
    b.meta.dirty == "yes" and " (dirty)" or "", b.meta.date or "?"))
  local fmt = metric == "cycles" and "%.1f" or "%.3f"
  local all, persuite, shown = {}, {}, {}
  for i = 1, #engines do all[i] = {} end
  for _, suite in ipairs(suites) do
    local header = { suite }
    for _, e in ipairs(engines) do header[#header + 1] = e end
    local rows = { header }
    local acc = {}
    for i = 1, #engines do acc[i] = {} end
    for _, key in ipairs(benches) do
      if bsuite[key] == suite then
        local row = { bname[key] }
        for i, e in ipairs(engines) do
          local ca, cb = a.cell[key .. "\0" .. e], b.cell[key .. "\0" .. e]
          local va, na, vb, nb
          if ca then va, na = val(ca, metric) end
          if cb then vb, nb = val(cb, metric) end
          if va and vb and vb > 0 then
            local x = va / vb
            acc[i][#acc[i] + 1] = x; all[i][#all[i] + 1] = x
            row[#row + 1] = string.format(fmt .. "%s→" .. fmt .. "%s **%.2fx**%s", va,
              ca.reused and "*" or "", vb, cb.reused and "*" or "", x,
              (na or nb) and "~" or "")
          else
            row[#row + 1] = "-"
          end
        end
        rows[#rows + 1] = row
      end
    end
    local g = { "**geomean**" }
    local any = false
    for i = 1, #engines do
      persuite[suite] = persuite[suite] or {}
      persuite[suite][i] = geomean(acc[i])
      any = any or persuite[suite][i] ~= nil
      g[#g + 1] = "**" .. fmtratio(persuite[suite][i]) .. "x**"
    end
    rows[#rows + 1] = g
    if any then
      shown[#shown + 1] = suite
      print("")
      print(mdtable(rows))
    else
      persuite[suite] = nil
    end
  end
  if #shown > 1 then
    local header = { "geomean" }
    for _, e in ipairs(engines) do header[#header + 1] = e end
    local rows = { header }
    for _, suite in ipairs(shown) do
      local row = { suite }
      for i = 1, #engines do row[#row + 1] = fmtratio(persuite[suite][i]) .. "x" end
      rows[#rows + 1] = row
    end
    local row = { "**all**" }
    for i = 1, #engines do row[#row + 1] = "**" .. fmtratio(geomean(all[i])) .. "x**" end
    rows[#rows + 1] = row
    print("")
    print(mdtable(rows))
  end
  print("")
  print(string.format("Cells: min %s in %s → min %s in %s, speedup = %s/%s " ..
    "(>1 means %s is faster). '~' = noisy in either run.%s",
    metric == "cycles" and "Mcycles" or "time", la, metric == "cycles" and "Mcycles" or "time",
    lb, la, lb, lb, why and (" Wall time because " .. why .. ".") or ""))
  local rl = reused_labels(a, b)
  if rl then
    print("")
    print("`*` = time not measured in that run but reused from " .. rl .. ".")
  end
end

-- per benchmark of a results TSV: suite, bench, hash and output line
local function outputs(path)
  local r = load(path)
  if not (r.header.hash and r.header.output) then
    die(path .. " has no 'hash'/'output' columns (recorded by an older " ..
      "runner?): cannot check it is current, re-record it with a full run")
  end
  for _, key in ipairs(r.benches) do
    for _, e in ipairs(r.engines) do
      local c = r.cell[key .. "\0" .. e]
      if c then print(c.suite .. "\t" .. c.bench .. "\t" .. c.hash .. "\t" .. c.output); break end
    end
  end
end

-- every cell of a results TSV with its value under the file's metric
-- (used by bench/profile.sh to weigh benchmarks by how far behind they are)
local function value(path)
  local r = load(path)
  local metric = pickmetric(r)
  for _, key in ipairs(r.benches) do
    for _, e in ipairs(r.engines) do
      local c = r.cell[key .. "\0" .. e]
      if c then print(table.concat({ c.suite, c.bench, e, tostring((val(c, metric))) }, "\t")) end
    end
  end
end

-- change of instructions and cycles from engine a to engine b, per program
local function quick(path, a, b)
  local r = load(path)
  local sum, n = { ins = 0, cyc = 0 }, 0
  local function pct(x) return string.format("%+.2f%%", 100 * (x - 1)) end
  print(string.format("%-20s %10s %9s %10s %9s", "program", "Minstr A", "change", "Mcycles A", "change"))
  for _, key in ipairs(r.benches) do
    local ca, cb = r.cell[key .. "\0" .. a], r.cell[key .. "\0" .. b]
    if not (ca.mcyc and cb.mcyc) then die("no cycle counts (perf_event_paranoid > 2?)") end
    local ins, cyc = cb.minstr / ca.minstr, cb.mcyc / ca.mcyc
    sum.ins = sum.ins + math.log(ins); sum.cyc = sum.cyc + math.log(cyc); n = n + 1
    local di, dc = ins - 1, cyc - 1
    local note = ""
    if math.abs(dc) >= QUICK_CYC then
      note = (di * dc > 0 and math.abs(di) >= math.abs(dc) / 4) and " *" or " layout?"
    end
    if ca.cnoisy or cb.cnoisy then note = note .. " ~" end
    print(string.format("%-20s %10.1f %9s %10.1f %9s%s", key, ca.minstr, pct(ins), ca.mcyc, pct(cyc), note))
  end
  print(string.format("%-20s %10s %9s %10s %9s", "geomean", "", pct(math.exp(sum.ins / n)), "",
    pct(math.exp(sum.cyc / n))))
  print(string.format("* cycles moved by >= %g%%; layout?: so, without a matching change of instructions " ..
    "(probably code placement); ~: runs vary by > %g%%", 100 * QUICK_CYC, 100 * NOISE))
end

local cmd = arg[1]
if cmd == "rows" then
  rows(arg[2], arg[3], arg[4], arg[5])
elseif cmd == "outputs" then
  outputs(arg[2])
elseif cmd == "md" then
  md(arg[2])
elseif cmd == "compare" then
  compare(arg[2], arg[3])
elseif cmd == "value" then
  value(arg[2])
elseif cmd == "quick" then
  quick(arg[2], arg[3], arg[4])
else
  die("usage: report.lua rows RAW ORDER RUNS [REF.tsv] | outputs REF.tsv | md FILE.tsv | " ..
    "compare A.tsv B.tsv | value FILE.tsv | quick FILE.tsv A B")
end
