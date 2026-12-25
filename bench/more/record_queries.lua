--@ other small=300
-- A report from sales records in the style of a query library: where, order_by
-- with several keys, group_by, aggregates and a formatted table. Sorting
-- records by composed comparison functions is the main part.

local n = tonumber(arg and arg[1]) or 32000

-- Query functions over lists of records ---------------------------------------

local function map(list, f)
  local out = {}
  for i, v in ipairs(list) do out[i] = f(v) end
  return out
end

local function where(list, test)
  local out = {}
  for _, v in ipairs(list) do
    if test(v) then out[#out + 1] = v end
  end
  return out
end

local function field(name)
  return function(record) return record[name] end
end

-- order_by(list, "region", "-amount", fn, ...): "-" means descending.
local function order_by(list, ...)
  local keys = {}
  for i, key in ipairs({ ... }) do
    if type(key) == "string" then
      local minus, name = key:match("^(%-?)(.+)$")
      keys[i] = { get = field(name), descending = minus == "-" }
    else
      keys[i] = { get = key, descending = false }
    end
  end
  local sorted = map(list, function(v) return v end)
  table.sort(sorted, function(a, b)
    for _, key in ipairs(keys) do
      local x, y = key.get(a), key.get(b)
      if x ~= y then
        if key.descending then x, y = y, x end
        return x < y
      end
    end
    return false
  end)
  return sorted
end

-- Groups in the order in which their first record comes.
local function group_by(list, key)
  local groups, index = {}, {}
  for _, record in ipairs(list) do
    local k = key(record)
    local group = index[k]
    if not group then
      group = { key = k, rows = {} }
      index[k] = group
      groups[#groups + 1] = group
    end
    group.rows[#group.rows + 1] = record
  end
  return groups
end

local aggregates = {
  count = function(rows) return #rows end,
  sum = function(rows, get)
    local total = 0
    for _, r in ipairs(rows) do total = total + get(r) end
    return total
  end,
  max = function(rows, get)
    local best = get(rows[1])
    for i = 2, #rows do best = math.max(best, get(rows[i])) end
    return best
  end,
  median = function(rows, get)
    local values = map(rows, get)
    table.sort(values)
    return values[math.floor((#values + 1) / 2)]
  end,
}

local function summarise(groups, spec)
  return map(groups, function(group)
    local row = { key = group.key }
    for name, call in pairs(spec) do
      row[name] = aggregates[call[1]](group.rows, call[2] and field(call[2]))
    end
    return row
  end)
end

local function money(cents)
  local whole = string.format("%d", math.floor(cents / 100))
  local grouped = whole:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return string.format("%s.%02d", grouped, cents % 100)
end

local function print_table(title, rows, columns)
  local widths = {}
  local lines = { map(columns, function(c) return c[1] end) }
  for _, row in ipairs(rows) do
    lines[#lines + 1] = map(columns, function(c)
      local value = row[c[2]]
      return c[3] and c[3](value) or type(value) == "number" and string.format("%d", value) or value
    end)
  end
  for _, line in ipairs(lines) do
    for i, cell in ipairs(line) do widths[i] = math.max(widths[i] or 0, #cell) end
  end
  print(title)
  for _, line in ipairs(lines) do
    for i, cell in ipairs(line) do
      local padding = (" "):rep(widths[i] - #cell)
      line[i] = columns[i][3] and padding .. cell or cell .. padding
    end
    print("  " .. table.concat(line, "  "))
  end
end

-- Data ------------------------------------------------------------------------

local seed = 123457
local function pick(from)
  seed = seed * 16807 % 2147483647
  if type(from) == "number" then return seed % from + 1 end
  return from[seed % #from + 1]
end

local regions = { "North", "South", "East", "West", "Overseas" }
local first = { "Ada", "Bob", "Carla", "Dmitri", "Eve", "Femi", "Goro", "Hana", "Ines", "Juan" }
local last = { "Alves", "Berg", "Costa", "Dahl", "Endo", "Fox", "Garcia", "Hill", "Ito" }
local products = { "anvil", "bolt", "crank", "drill", "easel", "flange", "gear", "hinge" }

local sales = {}
for i = 1, n do
  sales[i] = {
    id = i,
    region = pick(regions),
    seller = pick(first) .. " " .. pick(last),
    product = pick(products),
    date = string.format("%04d-%02d-%02d", 2020 + pick(4), pick(12), pick(28)),
    units = pick(20),
    price = 95 + pick(400) * 5,
    returned = pick(25) == 1,
  }
  sales[i].amount = sales[i].units * sales[i].price
end

-- Reports -----------------------------------------------------------------------

local hash = 0
local function digest(rows)
  for i, r in ipairs(rows) do hash = (hash * 31 + r.id * (i % 7 + 1)) % 1000000007 end
end

local kept = where(sales, function(s) return not s.returned end)
local total = aggregates.sum(kept, field("amount"))

local by_date = order_by(kept, "date", "region", "-amount", "id")
digest(by_date)
for i = 2, #by_date do
  local a, b = by_date[i - 1], by_date[i]
  if a.date > b.date or (a.date == b.date and a.region > b.region) then error("not sorted") end
end
digest(order_by(kept, function(s) return s.seller:match("%S+$") end, "seller", "-date", "id"))

local spec = { orders = { "count" }, amount = { "sum", "amount" }, best = { "max", "amount" }, median = { "median", "amount" } }
local by_region = order_by(summarise(group_by(kept, field("region")), spec), "-amount", "key")
print_table("Regions", by_region, {
  { "region", "key" }, { "orders", "orders" }, { "amount", "amount", money },
  { "largest", "best", money }, { "median", "median", money },
})
if aggregates.sum(by_region, field("amount")) ~= total then error("regions don't add up") end

local sellers = order_by(summarise(group_by(by_date, field("seller")), spec), "-amount", "key")
if aggregates.sum(sellers, field("amount")) ~= total then error("sellers don't add up") end
print_table("Best sellers", { sellers[1], sellers[2], sellers[3] },
  { { "seller", "key" }, { "orders", "orders" }, { "amount", "amount", money } })

-- the best sale of every product in every month
local months = group_by(by_date, function(s) return s.date:sub(1, 7) end)
local winners = 0
for _, month in ipairs(months) do
  for _, product in ipairs(group_by(month.rows, field("product"))) do
    local top = order_by(product.rows, "-amount", "date", "id")[1]
    if top.amount ~= aggregates.max(product.rows, field("amount")) then error("wrong winner") end
    digest({ top })
    winners = winners + 1
  end
end
print(string.format("%d records, %d months, %d winners, total %s, hash %d", #kept, #months, winners, money(total), hash))
