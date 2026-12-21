-- Business-style record processing: generate orders (tables with string
-- and number fields), group them by customer, product and region with
-- string keys, apply pricing rules and discounts, rank with table.sort and
-- comparator closures, and format a text report with string.format.
-- Money is kept in integer cents.

local N = tonumber(arg and arg[1]) or 45  -- number of batches

local format, concat, sort, rep = string.format, table.concat, table.sort, string.rep
local floor = math.floor
local unpack = table.unpack or unpack

local seed = 2024
local function rand(n)
  seed = (seed * 16807) % 2147483647
  return seed % n
end

---------------------------------------------------------------- catalog

local categories = { "hardware", "garden", "kitchen", "toys", "books", "office" }
local regions = { "north", "south", "east", "west", "central" }
local first = { "Ana", "Bruno", "Carla", "Diego", "Elisa", "Fabio", "Gina", "Hugo",
                "Iris", "Joao", "Karen", "Luis", "Marta", "Nuno", "Olga", "Paulo" }
local last = { "Silva", "Souza", "Costa", "Santos", "Oliveira", "Pereira", "Lima",
               "Gomes", "Ribeiro", "Alves" }

local products = {}
for i = 1, 120 do
  local cat = categories[rand(#categories) + 1]
  products[i] = {
    sku = format("%s-%04d", cat:sub(1, 3):upper(), i),
    name = cat .. " item " .. i,
    category = cat,
    price = 199 + rand(20000),          -- cents
    weight = 1 + rand(50),              -- 100 g units
  }
end

local customers = {}
for i = 1, 400 do
  local name = first[rand(#first) + 1] .. " " .. last[rand(#last) + 1]
  customers[i] = {
    id = format("C%05d", i),
    name = name,
    region = regions[rand(#regions) + 1],
    tier = (rand(10) < 2) and "gold" or ((rand(10) < 4) and "silver" or "regular"),
  }
end

local tier_discount = { gold = 10, silver = 5, regular = 0 }   -- percent

---------------------------------------------------------------- orders

local function make_order(id)
  local c = customers[rand(#customers) + 1]
  local lines = {}
  for i = 1, 1 + rand(5) do
    local p = products[rand(#products) + 1]
    lines[i] = { sku = p.sku, qty = 1 + rand(12), product = p }
  end
  return {
    id = format("ORD-%06d", id),
    customer = c.id,
    region = c.region,
    status = (rand(20) == 0) and "cancelled" or "shipped",
    lines = lines,
    month = 1 + rand(12),
  }
end

local customer_by_id = {}
for _, c in ipairs(customers) do customer_by_id[c.id] = c end

-- pricing rules: volume discount per line, tier discount per order,
-- free shipping above a threshold
local function price_order(o)
  local subtotal, weight = 0, 0
  for _, l in ipairs(o.lines) do
    local amount = l.product.price * l.qty
    if l.qty >= 10 then
      amount = amount - floor(amount * 8 / 100)
    elseif l.qty >= 5 then
      amount = amount - floor(amount * 3 / 100)
    end
    l.amount = amount
    subtotal = subtotal + amount
    weight = weight + l.product.weight * l.qty
  end
  local c = customer_by_id[o.customer]
  local discount = floor(subtotal * tier_discount[c.tier] / 100)
  local shipping = 0
  if subtotal - discount < 50000 then
    shipping = 500 + weight * 3
  end
  o.subtotal, o.discount, o.shipping = subtotal, discount, shipping
  o.total = subtotal - discount + shipping
  return o.total
end

---------------------------------------------------------------- aggregation

local function group_by(list, keyf)
  local groups = {}
  for i = 1, #list do
    local item = list[i]
    local k = keyf(item)
    local g = groups[k]
    if not g then
      g = {}
      groups[k] = g
    end
    g[#g + 1] = item
  end
  return groups
end

local function top_n(map, n, cmp)
  local arr = {}
  for k, v in pairs(map) do arr[#arr + 1] = { key = k, value = v } end
  sort(arr, cmp)
  local out = {}
  for i = 1, math.min(n, #arr) do out[i] = arr[i] end
  return out
end

local function money(cents)
  local sign = cents < 0 and "-" or ""
  cents = math.abs(cents)
  local units = floor(cents / 100)
  local s = format("%d", units)
  -- thousands separators
  local formatted = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
  if formatted:sub(1, 1) == "," then formatted = formatted:sub(2) end
  return format("%s$%s.%02d", sign, formatted, cents % 100)
end

local function report(orders, batch)
  local out = {}
  local function line(...) out[#out + 1] = format(...) end

  local shipped = {}
  for _, o in ipairs(orders) do
    if o.status == "shipped" then shipped[#shipped + 1] = o end
  end

  -- revenue per customer
  local by_customer = group_by(shipped, function(o) return o.customer end)
  local revenue = {}
  for cid, list in pairs(by_customer) do
    local sum = 0
    for _, o in ipairs(list) do sum = sum + o.total end
    revenue[cid] = sum
  end
  local best = top_n(revenue, 10, function(a, b)
    if a.value ~= b.value then return a.value > b.value end
    return a.key < b.key
  end)
  line("== batch %d: top customers ==", batch)
  for i, e in ipairs(best) do
    local c = customer_by_id[e.key]
    line("%2d. %-8s %-18s %-8s %14s", i, c.id, c.name, c.tier, money(e.value))
  end

  -- units and revenue per product
  local units, prod_rev = {}, {}
  for _, o in ipairs(shipped) do
    for _, l in ipairs(o.lines) do
      units[l.sku] = (units[l.sku] or 0) + l.qty
      prod_rev[l.sku] = (prod_rev[l.sku] or 0) + l.amount
    end
  end
  local topu = top_n(units, 5, function(a, b)
    if a.value ~= b.value then return a.value > b.value end
    return a.key < b.key
  end)
  line("== best sellers ==")
  for i, e in ipairs(topu) do
    line("%d. %s %5d units %14s", i, e.key, e.value, money(prod_rev[e.key]))
  end

  -- region x category matrix
  local matrix = {}
  for _, o in ipairs(shipped) do
    for _, l in ipairs(o.lines) do
      local key = o.region .. "/" .. l.product.category
      matrix[key] = (matrix[key] or 0) + l.amount
    end
  end
  line("== region x category ==")
  line("%-8s" .. rep(" %10s", #categories), "", unpack(categories))
  for _, r in ipairs(regions) do
    local cells = {}
    for i, cat in ipairs(categories) do
      cells[i] = format(" %10d", floor((matrix[r .. "/" .. cat] or 0) / 100))
    end
    line("%-8s%s", r, concat(cells))
  end

  -- monthly totals and a sorted list of the largest orders
  local monthly = {}
  for m = 1, 12 do monthly[m] = 0 end
  for _, o in ipairs(shipped) do monthly[o.month] = monthly[o.month] + o.total end
  local mparts, msum, rsum = {}, 0, 0
  for m = 1, 12 do
    mparts[m] = format("%d", floor(monthly[m] / 100))
    msum = msum + monthly[m]
  end
  for _, v in pairs(revenue) do rsum = rsum + v end
  assert(msum == rsum, "monthly and per-customer totals disagree")
  line("monthly: %s", concat(mparts, " "))

  local sorted = {}
  for i = 1, #shipped do sorted[i] = shipped[i] end
  sort(sorted, function(a, b)
    if a.total ~= b.total then return a.total > b.total end
    return a.id < b.id
  end)
  line("== largest orders ==")
  for i = 1, 5 do
    local o = sorted[i]
    line("%s %s %d lines %s (discount %s, shipping %s)", o.id, o.customer, #o.lines,
      money(o.total), money(o.discount), money(o.shipping))
  end
  local cancelled = #orders - #shipped
  line("cancelled: %d of %d", cancelled, #orders)
  return concat(out, "\n")
end

---------------------------------------------------------------- main

-- known answers
assert(money(123456789) == "$1,234,567.89", money(123456789))
assert(money(-5) == "-$0.05")
assert(money(100000) == "$1,000.00")

local grand, checksum, report_bytes = 0, 0, 0
local next_id = 1
for batch = 1, N do
  local orders = {}
  for i = 1, 3000 do
    orders[i] = make_order(next_id)
    next_id = next_id + 1
    price_order(orders[i])
  end
  local text = report(orders, batch)
  report_bytes = report_bytes + #text
  for i = 1, #text, 3 do
    checksum = (checksum * 131 + text:byte(i)) % 2147483647
  end
  for _, o in ipairs(orders) do
    if o.status == "shipped" then grand = grand + o.total end
  end
end

print(format("inventory batches=%d orders=%d grand=%s report_bytes=%d checksum=%d",
  N, next_id - 1, money(grand), report_bytes, checksum))
