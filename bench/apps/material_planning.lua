--@ other small=3
-- Material requirements planning of a factory: reads products, bills of
-- materials and stock from text, spreads the demand of a year over all parts
-- (netting, lot sizes, lead times), checks the plan by running the store
-- week by week, and compares some what-if cases.
-- Usage: material_planning.lua [products]

local products = tonumber(arg and arg[1]) or 160
local WEEKS = 52

local rng = { state = 13579 }
function rng:int(lo, hi)
  self.state = self.state * 16807 % 2147483647
  return lo + self.state % (hi - lo + 1)
end

-- The master data as the office would export it: one item per line,
-- id;name;lead;stock;safety;rule;cost;hours;centre;part*count,part*count...
local function master_data(n)
  local out = {}
  local function item(prefix, i, lead, stock, rule, cost, hours, centre, parts)
    out[#out + 1] = string.format("%s%03d;%s;%d;%d;%d;%s;%.2f;%.2f;%s;%s", prefix, i,
      ({ F = "machine", A = "assembly", S = "subassembly", P = "part", R = "raw material" })[prefix] ..
      " no. " .. i, lead, stock, rng:int(0, 12), rule, cost, hours, centre, table.concat(parts, ","))
  end
  local function parts(prefix, range, kinds, most, list)
    local used = {}
    for _ = 1, kinds do
      local id = string.format("%s%03d", prefix, rng:int(1, range))
      if not used[id] then
        used[id] = true
        list[#list + 1] = id .. "*" .. rng:int(1, most)
      end
    end
    return list
  end
  local rules = { "exact", "exact", "lot 50", "weeks 3", "lot 200", "multiple 25" }
  local function rule() return rules[rng:int(1, #rules)] end
  local na, ns, np, nr = n * 2, n * 2, n * 3, n
  for i = 1, n do
    item("F", i, 1, rng:int(0, 30), "exact", 25, rng:int(20, 90) / 10, "final",
      parts("P", np, 2, 4, parts("A", na, 4, 2, {})))
  end
  for i = 1, na do
    item("A", i, rng:int(1, 2), rng:int(0, 60), rule(), 8, rng:int(5, 30) / 10, "assembly",
      parts("P", np, 3, 6, parts("S", ns, 2, 2, {})))
  end
  for i = 1, ns do
    item("S", i, 1, rng:int(0, 90), rule(), 3, rng:int(3, 12) / 10, i % 2 == 0 and "welding" or "assembly",
      parts("P", np, 3, 8, {}))
  end
  for i = 1, np do
    item("P", i, rng:int(1, 2), rng:int(0, 400), rule(), 1, rng:int(1, 5) / 20, i % 3 == 0 and "lathe" or "press",
      parts("R", nr, 1, 5, {}))
  end
  for i = 1, nr do
    item("R", i, rng:int(2, 4), rng:int(500, 6000), "lot 500", rng:int(20, 900) / 100, 0, "purchase", {})
  end
  return table.concat(out, "\n")
end

local lot_rules = {
  exact = function(need) return need end,
  lot = function(need, size) return math.max(need, size) end,
  multiple = function(need, size) return math.ceil(need / size) * size end,
}

local function split(line, separator)
  local fields = {}
  for f in (line .. separator):gmatch("([^" .. separator .. "]*)" .. separator) do
    fields[#fields + 1] = f
  end
  return fields
end

local function read_items(text)
  local items = {}
  for line in text:gmatch("[^\n]+") do
    local f = split(line, ";")
    local rule, size = f[6]:match("^(%a+)%s*(%d*)$")
    local it = {
      id = f[1], name = f[2], lead = tonumber(f[3]), stock = tonumber(f[4]), safety = tonumber(f[5]),
      rule = rule, size = tonumber(size), cost = tonumber(f[7]), hours = tonumber(f[8]), centre = f[9],
      parts = {}, used_in = {},
    }
    for id, count in f[10]:gmatch("(%w+)%*(%d+)") do
      it.parts[#it.parts + 1] = { id = id, count = tonumber(count) }
    end
    items[#items + 1] = it
    items[it.id] = it
  end
  for _, it in ipairs(items) do
    for _, p in ipairs(it.parts) do
      p.item = items[p.id] or error(it.id .. " needs the unknown part " .. p.id)
      table.insert(p.item.used_in, it)
    end
  end
  return items
end

-- An item is planned after all that contain it: sort by its lowest level.
local function by_level(items)
  local level = {}
  local function depth(it)
    if level[it] == "open" then error(it.id .. " contains itself") end
    if not level[it] then
      level[it] = "open"
      local d = 0
      for _, parent in ipairs(it.used_in) do d = math.max(d, depth(parent) + 1) end
      level[it] = d
    end
    return level[it]
  end
  local list = {}
  for i, it in ipairs(items) do
    depth(it)
    list[i] = it
  end
  table.sort(list, function(a, b)
    if level[a] ~= level[b] then return level[a] < level[b] end
    return a.id < b.id
  end)
  return list
end

local function unit_costs(sorted)
  local cost = {}
  for i = #sorted, 1, -1 do
    local it = sorted[i]
    local c = it.cost + 42 * it.hours
    for _, p in ipairs(it.parts) do c = c + p.count * cost[p.id] end
    cost[it.id] = c
  end
  return cost
end

local function make_demand(items)
  local demand = {}
  for _, it in ipairs(items) do
    if it.id:sub(1, 1) == "F" then
      local orders, base = {}, rng:int(2, 12)
      for week = 10, WEEKS do
        local season = 1 + 0.4 * math.sin(2 * math.pi * week / WEEKS)
        if rng:int(1, 3) > 1 then orders[week] = math.floor(base * season * rng:int(5, 15) / 10 + 0.5) end
      end
      demand[it.id] = orders
    end
  end
  return demand
end

-- options: factor on the demand, extra lead time for bought items
local function plan(sorted, demand, options)
  local plans = {}
  for _, it in ipairs(sorted) do
    local gross = {}
    for w = 1, WEEKS do gross[w] = 0 end
    plans[it.id] = { item = it, gross = gross, receipts = {}, orders = {}, late = 0 }
  end
  for id, orders in pairs(demand) do
    for w, count in pairs(orders) do
      plans[id].gross[w] = math.ceil(count * (options.factor or 1))
    end
  end
  for _, it in ipairs(sorted) do
    local p = plans[it.id]
    local lead = it.lead + (it.centre == "purchase" and options.delay or 0)
    local on_hand = it.stock
    for w = 1, WEEKS do
      on_hand = on_hand - p.gross[w]
      if on_hand < it.safety and p.gross[w] > 0 then
        local need = it.safety - on_hand
        local size
        if it.rule == "weeks" then
          size = need
          for ahead = w + 1, math.min(WEEKS, w + it.size - 1) do size = size + p.gross[ahead] end
        else
          size = lot_rules[it.rule](need, it.size)
        end
        local start = w - lead
        if start < 1 then
          start = 1
          p.late = p.late + 1
        end
        p.receipts[w] = size
        p.orders[#p.orders + 1] = { start = start, due = w, size = size }
        on_hand = on_hand + size
        for _, part in ipairs(it.parts) do
          local g = plans[part.id].gross
          g[start] = g[start] + size * part.count
        end
      end
    end
    p.final = on_hand
  end
  return plans
end

-- Books every movement again from the orders alone.
local function run_store(sorted, demand, plans, options)
  local stock, moves = {}, {}
  for w = 1, WEEKS do moves[w] = {} end
  local function book(week, id, count) table.insert(moves[week], { id = id, count = count }) end
  for _, it in ipairs(sorted) do
    stock[it.id] = it.stock
    for _, o in ipairs(plans[it.id].orders) do
      book(o.due, it.id, o.size)
      for _, part in ipairs(it.parts) do book(o.start, part.id, -o.size * part.count) end
    end
    for w = 1, WEEKS do
      local count = demand[it.id] and demand[it.id][w]
      if count then book(w, it.id, -math.ceil(count * (options.factor or 1))) end
    end
  end
  local value, cost = 0, unit_costs(sorted)
  for w = 1, WEEKS do
    for _, m in ipairs(moves[w]) do stock[m.id] = stock[m.id] + m.count end
    for _, it in ipairs(sorted) do
      if stock[it.id] < 0 then error(string.format("week %d: %s is missing", w, it.name)) end
      value = value + stock[it.id] * cost[it.id]
    end
  end
  for _, it in ipairs(sorted) do
    if stock[it.id] ~= plans[it.id].final then error("stock of " .. it.name .. " differs") end
  end
  return value / WEEKS
end

local function centre_load(sorted, plans)
  local load = {}
  for _, it in ipairs(sorted) do
    if it.hours > 0 then
      local weeks = load[it.centre] or {}
      load[it.centre] = weeks
      for _, o in ipairs(plans[it.id].orders) do
        weeks[o.start] = (weeks[o.start] or 0) + o.size * it.hours
      end
    end
  end
  return load
end

local function order_list(sorted, plans)
  local lines = {}
  for _, it in ipairs(sorted) do
    for _, o in ipairs(plans[it.id].orders) do
      lines[#lines + 1] = string.format("%02d %02d %-6s %7d %s", o.start, o.due, it.id, o.size, it.name)
    end
  end
  table.sort(lines)
  local h = 0
  for _, line in ipairs(lines) do
    for i = 1, #line, 3 do h = (h * 33 + line:byte(i)) % 2147483647 end
  end
  return #lines, h
end

local items = read_items(master_data(products))
local sorted = by_level(items)
local demand = make_demand(items)
local cost, dearest = unit_costs(sorted), items[1]
for _, it in ipairs(items) do
  if cost[it.id] > cost[dearest.id] then dearest = it end
end
print(string.format("%d items, dearest: %s at %.2f", #items, dearest.name, cost[dearest.id]))
local cases = {
  { name = "as ordered" },
  { name = "20% more", factor = 1.2 },
  { name = "late supplies", delay = 2 },
}
for _, case in ipairs(cases) do
  case.delay = case.delay or 0
  local plans = plan(sorted, demand, case)
  local value = run_store(sorted, demand, plans, case)
  local count, sum = order_list(sorted, plans)
  local late = 0
  for _, it in ipairs(sorted) do late = late + plans[it.id].late end
  print(string.format("%-14s %6d orders (%d late), mean stock value %.2f, list %d", case.name, count, late,
    value, sum))
  local load, parts = centre_load(sorted, plans), {}
  for _, name in ipairs { "final", "assembly", "welding", "lathe", "press" } do
    local peak, at, total = 0, 0, 0
    for w = 1, WEEKS do
      local h = load[name] and load[name][w] or 0
      total = total + h
      if h > peak then peak, at = h, w end
    end
    parts[#parts + 1] = string.format("%s %.1f h, peak week %d", name, total, at)
  end
  print("   " .. table.concat(parts, "; "))
end
