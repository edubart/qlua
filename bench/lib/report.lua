-- Tables of bench/run.sh, from its TSV file.
--   report.lua full FILE    speed, tiers and compilation, memory
--   report.lua quick FILE   change from engine A to B (quick.sh)
-- The file: a '#' line, then one line per run: kind, program, engine,
-- microseconds, cycles, instructions, peak KB, what compiling cost ('-', or
-- pieces, bytes and nanoseconds of tier 1 and then of tier 2), output.

local FIELDS = { "us", "cyc", "ins", "kb" }
local title, order, cells = "", {}, {}   -- cells[program][engine]: a list of runs
local kinds = {}

for line in io.lines(arg[2]) do
  if line:sub(1, 1) == "#" then title = line:sub(3)
  else
    local f = {}
    for x in (line .. "\t"):gmatch("(.-)\t") do f[#f + 1] = x end
    local kind, name, engine = f[1], f[2], f[3]
    if not cells[name] then
      cells[name] = {}; order[#order + 1] = name; kinds[name] = kind
    end
    local runs = cells[name][engine] or {}
    cells[name][engine] = runs
    local run = { cost = {} }
    for i, k in ipairs(FIELDS) do run[k] = tonumber(f[3 + i]) or 0 / 0 end
    for x in f[8]:gmatch("%d+") do run.cost[#run.cost + 1] = tonumber(x) end
    runs[#runs + 1] = run
  end
end

-- the least 'field' of the runs of a program on an engine; nil: not run
local function least(name, engine, field)
  local runs, best = cells[name][engine], nil
  for _, run in ipairs(runs or {}) do
    if not best or run[field] < best then best = run[field] end
  end
  return best
end

-- the median of 'field' over the least, less 1
local function spread(name, engine, field)
  local t = {}
  for _, run in ipairs(cells[name][engine] or {}) do t[#t + 1] = run[field] end
  table.sort(t)
  return #t > 0 and t[(#t + 1) // 2] / t[1] - 1 or 0
end

-- a / b of a field, more is better for engine 'b'
local function ratio(name, a, b, field)
  local x, y = least(name, a, field), least(name, b, field)
  return x and y and x / y
end

local function geomean(kind, f)
  local sum, n = 0, 0
  for _, name in ipairs(order) do
    local x = kinds[name] ~= "empty" and (kind == "all" or kinds[name] == kind) and f(name)
    if x then sum = sum + math.log(x); n = n + 1 end
  end
  return n > 0 and math.exp(sum / n) or nil
end

local function fmt(form, x) return x and form:format(x) or "" end

-- a table: columns { head, format, value(name), mean = true: with geomeans };
-- a column without any value (an engine that was not run) is left out
local function printtable(all)
  local columns = {}
  for _, c in ipairs(all) do
    for _, name in ipairs(order) do
      if name ~= "empty" and c[3](name) then columns[#columns + 1] = c; break end
    end
  end
  if #columns == 0 then print("Not measured.\n"); return end
  local head, rule = "| program |", "|:---|"
  for _, c in ipairs(columns) do
    head = head .. " " .. c[1] .. " |"; rule = rule .. "---:|"
  end
  print(head .. "\n" .. rule)
  local function row(name, label)
    local out = "| " .. label .. " |"
    for _, c in ipairs(columns) do out = out .. " " .. fmt(c[2], c[3](name)) .. " |" end
    print(out)
  end
  for _, kind in ipairs { "empty", "numeric", "other", "all" } do
    local n = 0
    for _, name in ipairs(order) do
      if kinds[name] == kind then
        n = n + 1
        row(name, name == "empty" and "(empty script)" or name)
      end
    end
    if n > 0 and kind ~= "empty" or kind == "all" then
      local out = "| **geomean, " .. kind .. "** |"
      for _, c in ipairs(columns) do
        out = out .. " " .. (c.mean and fmt("**" .. c[2] .. "**", geomean(kind, c[3])) or "") .. " |"
      end
      print(out)
    end
  end
  print()
end

local function versus(a, b, field)
  return function(name) return name ~= "empty" and ratio(name, a, b, field) or nil end
end

local function full()
  local jitlj = versus("luajit", "jit", "us")
  print("## Benchmark results\n\n" .. title .. "\n")
  print("Ratios are of wall time, the fastest run of each; above 1 means faster.\n")

  local function pct(engine) return function(name)
    return name ~= "empty" and cells[name][engine] and 100 * spread(name, engine, "us") or nil
  end end
  print("### Speed\n")
  printtable {
    { "stock, ms", "%.1f", function(name)
      local us = least(name, "stock", "us"); return us and us / 1000 end },
    { "LuaJIT vs stock", "%.2f", versus("stock", "luajit", "us"), mean = true },
    { "JIT vs stock", "%.2f", versus("stock", "jit", "us"), mean = true },
    { "JIT vs LuaJIT", "%.2f", jitlj, mean = true },
    { "spread LuaJIT, %", "%.1f", pct("luajit") },
    { "spread JIT, %", "%.1f", pct("jit") },
  }
  print("Spread: how far the median run is from the fastest.\n")
  local worst = {}
  for _, name in ipairs(order) do
    if jitlj(name) then worst[#worst + 1] = name end
  end
  table.sort(worst, function(a, b) return jitlj(a) < jitlj(b) end)
  for i, name in ipairs(worst) do worst[i] = ("%s %.2f"):format(name, jitlj(name)) end
  if #worst > 0 then
    print("Furthest behind LuaJIT: " .. table.concat(worst, ", ", 1, math.min(5, #worst)) .. ".\n")
  end

  -- the cheapest run, counted by time of both tiers
  local function cost(i, scale)
    return function(name)
      local best
      for _, run in ipairs(cells[name].cost or {}) do
        local c = run.cost
        if #c == 6 and (not best or c[3] + c[6] < best[3] + best[6]) then best = c end
      end
      return best and best[i] / scale
    end
  end
  local ms1, ms2 = cost(3, 1e6), cost(6, 1e6)
  print("### Tiers, and what compiling costs\n")
  printtable {
    { "interpreter vs stock", "%.2f", versus("stock", "interp", "us"), mean = true },
    { "tier 1 vs stock", "%.2f", versus("stock", "tier1", "us"), mean = true },
    { "both vs stock", "%.2f", versus("stock", "jit", "us"), mean = true },
    { "tier 1: functions", "%d", function(n) local x = cost(1, 1)(n); return x and x // 1 end },
    { "code, KB", "%.0f", cost(2, 1024) },
    { "compiling, ms", "%.2f", ms1 },
    { "tier 2: regions", "%d", function(n) local x = cost(4, 1)(n); return x and x // 1 end },
    { "code, KB", "%.0f", cost(5, 1024) },
    { "compiling, ms", "%.2f", ms2 },
    { "both compiling, % of the run", "%.1f", function(name)
      return ms1(name) and least(name, "jit", "us") and
             (ms1(name) + ms2(name)) * 1e5 / least(name, "jit", "us") end },
  }
  print("Regions: loops and function bodies, each version counted.\n")

  local function mb(engine) return function(name)
    local kb = least(name, engine, "kb"); return kb and kb / 1024 end end
  print("### Peak memory\n")
  printtable {
    { "stock, MB", "%.1f", mb("stock") },
    { "LuaJIT, MB", "%.1f", mb("luajit") },
    { "interpreter, MB", "%.1f", mb("interp") },
    { "JIT, MB", "%.1f", mb("jit") },
    { "JIT / stock", "%.2f", versus("jit", "stock", "kb"), mean = true },
    { "JIT / LuaJIT", "%.2f", versus("jit", "luajit", "kb"), mean = true },
  }
end

local function quick()
  local ins, cyc = versus("B", "A", "ins"), versus("B", "A", "cyc")
  local function change(x) return ("%+.2f%%"):format(100 * (x - 1)) end
  print(("%-14s %10s %9s %10s %9s"):format("program", "Minstr A", "change", "Mcycles A", "change"))
  for _, name in ipairs(order) do
    if name ~= "empty" then
      local di, dc, note = ins(name) - 1, cyc(name) - 1, ""
      if math.abs(dc) >= 0.02 then
        note = (di * dc > 0 and math.abs(di) >= math.abs(dc) / 4) and " *" or " layout?"
      end
      if math.max(spread(name, "A", "cyc"), spread(name, "B", "cyc")) > 0.03 then note = note .. " ~" end
      print(("%-14s %10.1f %9s %10.1f %9s%s"):format(name, least(name, "A", "ins") / 1e6,
        change(ins(name)), least(name, "A", "cyc") / 1e6, change(cyc(name)), note))
    end
  end
  for _, kind in ipairs { "numeric", "other", "all" } do
    if geomean(kind, ins) then
      print(("geomean %-17s %9s %10s %9s"):format(kind, change(geomean(kind, ins)), "",
        change(geomean(kind, cyc))))
    end
  end
  print("*: cycles moved by 2% or more; layout?: so, but instructions did not; ~: runs vary")
end

if arg[1] == "quick" then quick() else full() end
