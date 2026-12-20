-- Helper for bench/run.sh (run with bench/.build/lua-stock).
--
--   report.lua rows RAW ORDER RUNS [REF.tsv]  -> TSV column header + rows
--   report.lua outputs REF.tsv                -> 'bench hash output' lines
--   report.lua md RESULTS.tsv                 -> markdown table on stdout
--   report.lua compare A.tsv B.tsv            -> markdown speedup table
--
-- RAW: one line per measured (bench, engine), tab-separated:
--   bench engine hash output times_us(space-separated)
-- ORDER: comma-separated engine names (engines.conf order) for the columns.
-- REF: results of an earlier run; its rows for engines not in RAW are copied
-- ('src' column = the label they come from) after checking that every
-- benchmark's file hash and output line are unchanged.
--
-- TSV format: '# key: value' header lines, then a column header line, then
-- one row per (bench, engine) with the columns in COLS.

local COLS = { "bench", "engine", "min_s", "median_s", "stddev_s", "runs",
  "src", "hash", "output", "times_s" }
local NOISE = 0.05 -- stddev/median above this marks a cell as noisy ('~')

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

-- parse a results TSV
local function load(path)
  local r = { meta = {}, benches = {}, engines = {}, cell = {}, path = path }
  local seenb, seene, header = {}, {}, nil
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
        local b, e = c.bench, c.engine
        if not seenb[b] then seenb[b] = true; r.benches[#r.benches + 1] = b end
        if not seene[e] then seene[e] = true; r.engines[#r.engines + 1] = e end
        c.min = tonumber(c.min_s)
        c.median = tonumber(c.median_s)
        c.stddev = tonumber(c.stddev_s) or 0
        c.noisy = c.median and c.median > 0 and c.stddev / c.median > NOISE
        c.reused = c.src and c.src ~= "-" and c.src ~= "" and c.src or nil
        r.cell[b .. "\0" .. e] = c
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
    local b, e = f[1], f[2]
    if not cells[b] then cells[b] = {}; benches[#benches + 1] = b end
    measured[e] = true
    local ts, shown = {}, {}
    for t in f[5]:gmatch("%d+") do ts[#ts + 1] = tonumber(t) / 1e6 end
    for i, t in ipairs(ts) do shown[i] = string.format("%.4f", t) end
    local mn, med, sd = stats(ts)
    cells[b][e] = {
      bench = b, engine = e, min_s = string.format("%.6f", mn),
      median_s = string.format("%.6f", med), stddev_s = string.format("%.6f", sd),
      runs = runs, src = "-", hash = f[3], output = f[4],
      times_s = table.concat(shown, ","),
    }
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
    for _, b in ipairs(benches) do
      local any = next(cells[b])
      local mine = cells[b][any]
      for _, e in ipairs(ref.engines) do
        local c = ref.cell[b .. "\0" .. e]
        if c and not measured[e] then
          -- run.sh checks this before timing; this is a safety net
          if c.hash ~= mine.hash then
            die(string.format("refusing to reuse %s: benchmark '%s' changed since it " ..
              "was recorded (file hash %s, now %s). Re-record %s with a full run.",
              ref.label, b, tostring(c.hash), mine.hash, ref.label))
          elseif c.output ~= mine.output then
            die(string.format("%s: output MISMATCH with %s: '%s' there, '%s' now",
              b, ref.label, tostring(c.output), mine.output))
          end
          local row = {}
          for _, k in ipairs(COLS) do row[k] = c[k] or "NA" end
          row.src = c.reused or ref.label
          cells[b][e] = row
          copied = copied + 1
        end
      end
    end
    if copied == 0 then
      io.stderr:write("report.lua: warning: nothing reused from " .. ref.label .. "\n")
    end
  end

  print(table.concat(COLS, "\t"))
  for _, b in ipairs(benches) do
    for _, e in ipairs(engines) do
      local c = cells[b][e]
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

local function md(path)
  local r = load(path)
  local function get(b, e) return r.cell[b .. "\0" .. e] end
  local has, reused = {}, {}
  for _, e in ipairs(r.engines) do has[e] = true end
  for _, c in pairs(r.cell) do if c.reused then reused[c.engine] = true end end

  -- ratio columns: {label, base, engine}; ratio = base_time / engine_time
  local ratios = {}
  for _, base in ipairs({ "stock", "luajit" }) do
    if has[base] then
      for _, e in ipairs(r.engines) do
        if e ~= base then ratios[#ratios + 1] = { e .. " x vs " .. base, base, e } end
      end
    end
  end

  local header = { "bench" }
  for _, e in ipairs(r.engines) do header[#header + 1] = e .. " (s)" .. (reused[e] and "*" or "") end
  for _, rc in ipairs(ratios) do header[#header + 1] = rc[1] end
  local rows = { header }
  local acc = {}
  for i = 1, #ratios do acc[i] = {} end

  for _, b in ipairs(r.benches) do
    local row = { b }
    for _, e in ipairs(r.engines) do
      local c = get(b, e)
      row[#row + 1] = c and (string.format("%.3f", c.min) .. (c.noisy and "~" or "")) or "-"
    end
    for i, rc in ipairs(ratios) do
      local cb, ce = get(b, rc[2]), get(b, rc[3])
      local x = cb and ce and ce.min > 0 and cb.min / ce.min or nil
      if x then acc[i][#acc[i] + 1] = x end
      row[#row + 1] = fmtratio(x)
    end
    rows[#rows + 1] = row
  end
  local g = { "**geomean**" }
  for _ = 1, #r.engines do g[#g + 1] = "" end
  for i = 1, #ratios do
    local x = geomean(acc[i])
    g[#g + 1] = x and ("**" .. fmtratio(x) .. "**") or "-"
  end
  rows[#rows + 1] = g

  local m = r.meta
  print(string.format("## Benchmark results: %s", r.label))
  print("")
  print(string.format("commit %s%s · %s · cpu %s pinned · governor %s / epp %s · %s",
    m.commit or "?", m.dirty == "yes" and " (dirty)" or "", m.cpu_model or "?",
    m.pinned_cpu or "?", m.governor or "?", m.epp or "?", m.date or "?"))
  print("")
  print(mdtable(rows))
  print("")
  print(string.format("Times are the MIN wall-clock seconds of %s runs (every run's output " ..
    "verified). 'x vs B' = B_time / engine_time (>1 means faster than B). " ..
    "'~' = noisy (stddev > %d%% of median).", m.runs or "?", NOISE * 100))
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
  local engines = {}
  local inb = {}
  for _, e in ipairs(b.engines) do inb[e] = true end
  for _, e in ipairs(a.engines) do if inb[e] then engines[#engines + 1] = e end end
  if #engines == 0 then die("no engine in common between " .. pa .. " and " .. pb) end

  local benches, seen = {}, {}
  for _, r in ipairs({ a, b }) do
    for _, x in ipairs(r.benches) do
      if not seen[x] then seen[x] = true; benches[#benches + 1] = x end
    end
  end

  local header = { "bench" }
  for _, e in ipairs(engines) do header[#header + 1] = e end
  local rows = { header }
  local acc = {}
  for i = 1, #engines do acc[i] = {} end
  for _, bn in ipairs(benches) do
    local row = { bn }
    for i, e in ipairs(engines) do
      local ca, cb = a.cell[bn .. "\0" .. e], b.cell[bn .. "\0" .. e]
      if ca and cb and cb.min > 0 then
        local x = ca.min / cb.min
        acc[i][#acc[i] + 1] = x
        row[#row + 1] = string.format("%.3f%s→%.3f%s **%.2fx**%s", ca.min,
          ca.reused and "*" or "", cb.min, cb.reused and "*" or "", x,
          (ca.noisy or cb.noisy) and "~" or "")
      else
        row[#row + 1] = "-"
      end
    end
    rows[#rows + 1] = row
  end
  local g = { "**geomean**" }
  for i = 1, #engines do g[#g + 1] = "**" .. fmtratio(geomean(acc[i])) .. "x**" end
  rows[#rows + 1] = g

  print(string.format("## Speedup: %s → %s", la, lb))
  print("")
  print(string.format("%s: commit %s%s, %s", la, a.meta.commit or "?",
    a.meta.dirty == "yes" and " (dirty)" or "", a.meta.date or "?"))
  print(string.format("%s: commit %s%s, %s", lb, b.meta.commit or "?",
    b.meta.dirty == "yes" and " (dirty)" or "", b.meta.date or "?"))
  print("")
  print(mdtable(rows))
  print("")
  print(string.format("Cells: min time in %s → min time in %s, speedup = %s/%s " ..
    "(>1 means %s is faster). '~' = noisy in either run.", la, lb, la, lb, lb))
  local rl = reused_labels(a, b)
  if rl then
    print("")
    print("`*` = time not measured in that run but reused from " .. rl .. ".")
  end
end

-- per benchmark of a results TSV: hash and output line (from any engine)
local function outputs(path)
  local r = load(path)
  if not (r.header.hash and r.header.output) then
    die(path .. " has no 'hash'/'output' columns (recorded by an older " ..
      "runner?): cannot check it is current, re-record it with a full run")
  end
  for _, b in ipairs(r.benches) do
    for _, e in ipairs(r.engines) do
      local c = r.cell[b .. "\0" .. e]
      if c then print(b .. "\t" .. c.hash .. "\t" .. c.output); break end
    end
  end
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
else
  die("usage: report.lua rows RAW ORDER RUNS [REF.tsv] | outputs REF.tsv | md FILE.tsv | " ..
    "compare A.tsv B.tsv")
end
