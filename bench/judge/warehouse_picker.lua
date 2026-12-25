--@ other small=1257
-- Warehouse day: goods arrive in dated lots, orders reserve stock first-expired
-- first-out, pickers walk the aisles, and shortages become back-orders.

local ORDERS = tonumber(arg and arg[1]) or 58000

local Random = {}
Random.__index = Random
function Random.new(seed) return setmetatable({ s = seed }, Random) end
function Random:below(n)
  self.s = (self.s * 16807) % 2147483647
  return self.s % n
end
function Random:pick(list) return list[self:below(#list) + 1] end

local rng = Random.new(8128)

local Stock = {}
Stock.__index = Stock

function Stock.new()
  return setmetatable({ items = {}, skus = {}, moves = 0 }, Stock)
end

function Stock:define(sku, info)
  if self.items[sku] then error("duplicate sku " .. sku) end
  info.sku, info.lots, info.onHand = sku, {}, 0
  self.items[sku] = info
  self.skus[#self.skus + 1] = sku
end

function Stock:receive(sku, qty, expires, bin)
  local item = self.items[sku]
  if not item then error("unknown sku " .. sku, 0) end
  local at = #item.lots + 1
  while at > 1 and item.lots[at - 1].expires > expires do at = at - 1 end
  table.insert(item.lots, at, { qty = qty, expires = expires, bin = bin })
  item.onHand = item.onHand + qty
  self.moves = self.moves + 1
end

function Stock:dropExpired(today)
  local lost = 0
  for _, sku in ipairs(self.skus) do
    local item = self.items[sku]
    while item.lots[1] and item.lots[1].expires <= today do
      local lot = table.remove(item.lots, 1)
      item.onHand = item.onHand - lot.qty
      lost = lost + lot.qty
    end
  end
  return lost
end

-- returns a list of picks and the quantity that could not be served
function Stock:take(sku, qty)
  local item = self.items[sku]
  if not item then error("unknown sku " .. sku, 0) end
  local picks = {}
  while qty > 0 and item.lots[1] do
    local lot = item.lots[1]
    local n = math.min(qty, lot.qty)
    lot.qty = lot.qty - n
    item.onHand = item.onHand - n
    qty = qty - n
    picks[#picks + 1] = { bin = lot.bin, sku = sku, qty = n }
    if lot.qty == 0 then table.remove(item.lots, 1) end
  end
  self.moves = self.moves + #picks
  return picks, qty
end

local function parseBin(bin)
  local aisle, shelf = bin:match("^(%u)%-(%d+)$")
  return aisle:byte() - 64, tonumber(shelf)
end

local function walkingDistance(picks)
  table.sort(picks, function(a, b)
    if a.bin == b.bin then return a.sku < b.sku end
    return a.bin < b.bin
  end)
  local distance, aisle, shelf = 0, 1, 0
  for _, p in ipairs(picks) do
    local a, s = parseBin(p.bin)
    if a ~= aisle then
      distance = distance + shelf + s + 6 * (a - aisle)
    else
      distance = distance + math.abs(s - shelf)
    end
    aisle, shelf = a, s
  end
  return distance + shelf + 6 * (aisle - 1)
end

local colours = { "red", "blue", "green", "black" }
local kinds = { "mug", "lamp", "chair", "rug", "clock", "vase", "shelf" }
local stock = Stock.new()
for k, kind in ipairs(kinds) do
  for c, colour in ipairs(colours) do
    stock:define(kind .. "/" .. colour, { price = k * 350 + c * 25, weight = k * 40 })
  end
end

local function randomBin()
  return string.format("%s-%02d", string.char(65 + rng:below(8)), 1 + rng:below(40))
end

local function randomOrder(id)
  local lines = {}
  for i = 1, 1 + rng:below(5) do
    local sku = rng:pick(stock.skus)
    if rng:below(200) == 0 then sku = sku .. "-old" end
    lines[i] = { sku = sku, qty = 1 + rng:below(6) }
  end
  return { id = id, lines = lines, express = rng:below(5) == 0 }
end

local function fulfil(order)
  local picks, missing, cents = {}, {}, 0
  for _, line in ipairs(order.lines) do
    local got, short = stock:take(line.sku, line.qty)
    for _, p in ipairs(got) do picks[#picks + 1] = p end
    cents = cents + (line.qty - short) * stock.items[line.sku].price
    if short > 0 then missing[#missing + 1] = { sku = line.sku, qty = short } end
  end
  if order.express then cents = cents + 990 end
  return { picks = picks, missing = missing, cents = cents }
end

local day, totals = 0, { revenue = 0, walked = 0, backorders = 0, rejected = 0, expired = 0 }
local waiting = {}
for id = 1, ORDERS do
  if id % 100 == 1 then
    day = day + 1
    totals.expired = totals.expired + stock:dropExpired(day)
    for _ = 1, 24 do
      stock:receive(rng:pick(stock.skus), 34 + rng:below(25), day + 3 + rng:below(20), randomBin())
    end
    local still = {}
    for _, b in ipairs(waiting) do
      local _, short = stock:take(b.sku, b.qty)
      if short > 0 then still[#still + 1] = { sku = b.sku, qty = short } end
    end
    waiting = still
  end
  local ok, result = pcall(fulfil, randomOrder(id))
  if ok then
    totals.revenue = totals.revenue + result.cents
    totals.walked = totals.walked + walkingDistance(result.picks)
    for _, m in ipairs(result.missing) do
      waiting[#waiting + 1] = m
      totals.backorders = totals.backorders + 1
    end
  else
    totals.rejected = totals.rejected + 1
  end
end

local left = 0
for _, sku in ipairs(stock.skus) do left = left + stock.items[sku].onHand end
print(string.format("days %d revenue %.2f walked %d m", day, totals.revenue / 100, totals.walked))
print(string.format("backorders %d (open %d) rejected %d expired %d", totals.backorders, #waiting, totals.rejected, totals.expired))
print(string.format("stock left %d, movements %d", left, stock.moves))
