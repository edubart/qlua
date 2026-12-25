--@ other small=1500
-- Bookkeeping for a shop: purchases, sales, returns and payments are posted to a double-entry
-- ledger, stock is costed first-in first-out, and each month is closed with a trial balance.
-- All money is in whole cents. N is the number of business events.
local n = tonumber(arg and arg[1]) or 125000

local Rng = { x = 555 }
function Rng.int(lo, hi)
  Rng.x = Rng.x * 16807 % 2147483647
  return lo + Rng.x % (hi - lo + 1)
end

local function money(cents)
  local sign = cents < 0 and "-" or ""
  local a = math.abs(cents)
  return string.format("%s%d.%02d", sign, math.floor(a / 100), a % 100)
end

-- ledger ----------------------------------------------------------------------
local Ledger = {}
Ledger.__index = Ledger

local CHART = {
  { "cash", "asset" }, { "receivable", "asset" }, { "inventory", "asset" },
  { "payable", "liability" }, { "vat", "liability" },
  { "capital", "equity" }, { "retained", "equity" },
  { "sales", "income" }, { "returns", "income" },
  { "cogs", "expense" }, { "wages", "expense" }, { "writeoff", "expense" },
}

function Ledger.new()
  local self = setmetatable({ accounts = {}, journal = {}, entries = 0 }, Ledger)
  for i, row in ipairs(CHART) do
    self.accounts[row[1]] = { name = row[1], kind = row[2], balance = 0, moves = 0 }
  end
  return self
end

-- lines are pairs "account, amount"; debits positive, credits negative
function Ledger:post(memo, ...)
  local total = 0
  local lines = {}
  for i = 1, select("#", ...), 2 do
    local name, amount = select(i, ...)
    local account = self.accounts[name]
    if not account then error("unknown account " .. tostring(name)) end
    account.balance = account.balance + amount
    account.moves = account.moves + 1
    total = total + amount
    lines[#lines + 1] = { account = account, amount = amount }
  end
  if total ~= 0 then error("unbalanced entry: " .. memo) end
  self.entries = self.entries + 1
  self.journal[#self.journal + 1] = { id = self.entries, memo = memo, lines = lines }
end

function Ledger:sum(kind)
  local s = 0
  for _, row in ipairs(CHART) do
    if row[2] == kind then s = s + self.accounts[row[1]].balance end
  end
  return s
end

-- stock -----------------------------------------------------------------------
local function newItem(sku, cost)
  return { sku = sku, cost = cost, lots = {}, first = 1, last = 0, onHand = 0, sold = 0 }
end

local function receive(item, qty, cost)
  item.last = item.last + 1
  item.lots[item.last] = { qty = qty, cost = cost }
  item.onHand = item.onHand + qty
end

local function issue(item, qty)
  assert(qty <= item.onHand, "selling what is not there")
  local value = 0
  item.onHand = item.onHand - qty
  while qty > 0 do
    local lot = item.lots[item.first]
    local take = lot.qty < qty and lot.qty or qty
    lot.qty = lot.qty - take
    qty = qty - take
    value = value + take * lot.cost
    if lot.qty == 0 then
      item.lots[item.first] = nil
      item.first = item.first + 1
    end
  end
  return value
end

local function stockValue(item)
  local v = 0
  for i = item.first, item.last do
    v = v + item.lots[i].qty * item.lots[i].cost
  end
  return v
end

-- business --------------------------------------------------------------------
local ledger = Ledger.new()
ledger:post("opening", "cash", 20000000, "capital", -20000000)

local items = {}
for i = 1, 120 do
  items[i] = newItem(string.format("SKU-%03d", i), Rng.int(50, 4000))
end

local invoices, bills = {}, {}
local recentSales = {}
local counts = { buy = 0, sell = 0, back = 0, collect = 0, pay = 0, lose = 0, short = 0 }

local events = {}

function events.buy()
  local item = items[Rng.int(1, #items)]
  local qty = Rng.int(5, 60)
  item.cost = math.max(20, item.cost + Rng.int(-30, 32))
  receive(item, qty, item.cost)
  local value = qty * item.cost
  ledger:post("purchase " .. item.sku, "inventory", value, "payable", -value)
  bills[#bills + 1] = value
end

function events.sell()
  local item = items[Rng.int(1, #items)]
  local qty = Rng.int(1, 12)
  if qty > item.onHand then
    counts.short = counts.short + 1
    return events.buy()
  end
  local cost = issue(item, qty)
  local price = math.floor(item.cost * 145 / 100) * qty
  local tax = math.floor((price * 19 + 50) / 100)
  local credit = Rng.int(1, 10) <= 4
  ledger:post("sale " .. item.sku,
    credit and "receivable" or "cash", price + tax,
    "sales", -price,
    "vat", -tax,
    "cogs", cost,
    "inventory", -cost)
  item.sold = item.sold + qty
  if credit then invoices[#invoices + 1] = price + tax end
  recentSales[#recentSales + 1] = { item = item, qty = qty, cost = cost, price = price, tax = tax }
  if #recentSales > 50 then table.remove(recentSales, 1) end
end

function events.back()
  if #recentSales == 0 then return end
  local s = table.remove(recentSales, Rng.int(1, #recentSales))
  local unit = math.floor(s.cost / s.qty)
  local rest = s.cost - unit * (s.qty - 1)
  if s.qty > 1 then receive(s.item, s.qty - 1, unit) end
  receive(s.item, 1, rest)
  s.item.sold = s.item.sold - s.qty
  ledger:post("return " .. s.item.sku,
    "returns", s.price, "vat", s.tax, "cash", -(s.price + s.tax),
    "inventory", s.cost, "cogs", -s.cost)
end

function events.collect()
  local amount = table.remove(invoices)
  if amount then ledger:post("receipt", "cash", amount, "receivable", -amount) end
end

function events.pay()
  local amount = table.remove(bills)
  if amount and amount <= ledger.accounts.cash.balance then
    ledger:post("payment", "payable", amount, "cash", -amount)
  else
    bills[#bills + 1] = amount
  end
end

function events.lose()
  local item = items[Rng.int(1, #items)]
  if item.onHand > 0 then
    local value = issue(item, 1)
    ledger:post("damaged " .. item.sku, "writeoff", value, "inventory", -value)
  end
end

local MIX = { { "sell", 46 }, { "buy", 14 }, { "back", 4 }, { "collect", 18 }, { "pay", 16 }, { "lose", 2 } }

local function pick()
  local r = Rng.int(1, 100)
  for _, m in ipairs(MIX) do
    r = r - m[2]
    if r <= 0 then return m[1] end
  end
end

local months, checksum, lines = 0, 0, 0

local function closeMonth()
  months = months + 1
  ledger:post("wages", "wages", 250000, "cash", -250000)
  local trial = 0
  for _, account in pairs(ledger.accounts) do trial = trial + account.balance end
  assert(trial == 0, "trial balance is off")
  local stock = 0
  for _, item in ipairs(items) do stock = stock + stockValue(item) end
  assert(stock == ledger.accounts.inventory.balance, "stock and books disagree")
  local profit = -(ledger:sum("income") + ledger:sum("expense"))
  local closing = {}
  for _, row in ipairs(CHART) do
    local a = ledger.accounts[row[1]]
    if (a.kind == "income" or a.kind == "expense") and a.balance ~= 0 then
      closing[#closing + 1] = a.name
      closing[#closing + 1] = -a.balance
    end
  end
  closing[#closing + 1] = "retained"
  closing[#closing + 1] = -profit
  ledger:post("close", (table.unpack or unpack)(closing))
  for _, entry in ipairs(ledger.journal) do
    for _, l in ipairs(entry.lines) do
      lines = lines + 1
      checksum = (checksum * 31 + math.abs(l.amount) + #entry.memo) % 1000000007
    end
  end
  ledger.journal = {}
end

for i = 1, n do
  local what = pick()
  events[what]()
  counts[what] = counts[what] + 1
  if i % 2000 == 0 then closeMonth() end
end
closeMonth()

local top = {}
for i, item in ipairs(items) do top[i] = item end
table.sort(top, function(a, b)
  if a.sold ~= b.sold then return a.sold > b.sold end
  return a.sku < b.sku
end)

local a = ledger.accounts
print(string.format("sell %d buy %d return %d collect %d pay %d damage %d short %d",
  counts.sell, counts.buy, counts.back, counts.collect, counts.pay, counts.lose, counts.short))
print(string.format("months %d entries %d lines %d check %d", months, ledger.entries, lines, checksum))
print("cash " .. money(a.cash.balance) .. " receivable " .. money(a.receivable.balance) ..
  " inventory " .. money(a.inventory.balance))
print("payable " .. money(-a.payable.balance) .. " vat " .. money(-a.vat.balance) ..
  " retained " .. money(-a.retained.balance))
print(string.format("best sellers %s:%d %s:%d %s:%d",
  top[1].sku, top[1].sold, top[2].sku, top[2].sold, top[3].sku, top[3].sold))
assert(ledger:sum("asset") + ledger:sum("liability") + ledger:sum("equity") == 0)
