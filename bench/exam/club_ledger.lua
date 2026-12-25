--@ other small=3
-- Double entry book-keeping for a sports club. Amounts are whole cents. Faulty
-- transactions must be refused and leave the books untouched.

local YEARS = tonumber(arg and arg[1]) or 210

-- tiny class helper
local function class(parent)
  local c = {}
  c.__index = c
  if parent then setmetatable(c, { __index = parent }) end
  function c.new(...)
    local o = setmetatable({}, c)
    o:init(...)
    return o
  end
  return c
end

local function money(cents)
  local sign = cents < 0 and "-" or ""
  cents = math.abs(cents)
  local whole = string.format("%d", math.floor(cents / 100))
  local grouped = whole:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return string.format("%s%s.%02d", sign, grouped, cents % 100)
end

local Account = class()
function Account:init(code, name)
  self.code, self.name = code, name
  self.debit, self.credit = 0, 0
  self.entries = {}
end
function Account:post(entry)
  self.debit = self.debit + math.max(entry.amount, 0)
  self.credit = self.credit - math.min(entry.amount, 0)
  self.entries[#self.entries + 1] = entry
end
function Account:balance() return self.debit - self.credit end
function Account:check() end

local Asset = class(Account)
Asset.kind = "asset"
function Asset:check(amount)
  if self:balance() + amount < 0 then
    error({ code = "overdrawn", account = self.name, missing = -(self:balance() + amount) })
  end
end

local Liability = class(Account)
Liability.kind = "liability"
function Liability:balance() return self.credit - self.debit end

local Income = class(Liability)
Income.kind = "income"

local Expense = class(Account)
Expense.kind = "expense"
function Expense:init(code, name, budget)
  Account.init(self, code, name)
  self.budget = budget
end
function Expense:overBudget() return self.budget and self:balance() > self.budget end

local Ledger = class()
function Ledger:init()
  self.accounts, self.byCode, self.journal, self.refused = {}, {}, {}, {}
end
function Ledger:open(account)
  self.byCode[account.code] = account
  self.accounts[#self.accounts + 1] = account
  table.sort(self.accounts, function(a, b) return a.code < b.code end)
  return account
end

-- post(date, text, code, amount, code, amount, ...)
function Ledger:post(date, text, ...)
  local lines, sum = {}, 0
  for i = 1, select("#", ...), 2 do
    local code, amount = select(i, ...)
    local account = self.byCode[code]
    if not account then error({ code = "no account", account = code }) end
    if amount ~= math.floor(amount) then error({ code = "fraction", account = code }) end
    account:check(amount)
    lines[#lines + 1] = { account = account, amount = amount, date = date, text = text }
    sum = sum + amount
  end
  if sum ~= 0 then error({ code = "unbalanced", account = text, missing = sum }) end
  for _, l in ipairs(lines) do l.account:post(l) end
  self.journal[#self.journal + 1] = { date = date, text = text, lines = lines }
end

function Ledger:try(...)
  local ok, err = pcall(self.post, self, ...)
  if not ok then
    if type(err) ~= "table" then error(err, 0) end
    self.refused[err.code] = (self.refused[err.code] or 0) + 1
  end
  return ok
end

function Ledger:trialBalance()
  local d, c = 0, 0
  for _, a in ipairs(self.accounts) do d, c = d + a.debit, c + a.credit end
  return d, c
end

function Ledger:totals(kind, t)
  for _, a in ipairs(self.accounts) do
    if a.kind == kind then t = t + a:balance() end
  end
  return t
end

-- moves income and expenses into the club's capital
function Ledger:closeYear(date)
  for _, a in ipairs(self.accounts) do
    if a.kind == "income" and a:balance() ~= 0 then
      self:post(date, "closing " .. a.name, a.code, a:balance(), 2900, -a:balance())
    elseif a.kind == "expense" and a:balance() ~= 0 then
      self:post(date, "closing " .. a.name, 2900, a:balance(), a.code, -a:balance())
    end
  end
end

local books = Ledger.new()
for _, def in ipairs {
  { Asset, 1000, "cash" }, { Asset, 1100, "bank" }, { Asset, 1200, "stock" }, { Asset, 1300, "members owe" },
  { Liability, 2000, "suppliers" }, { Liability, 2100, "tax" }, { Liability, 2900, "capital" },
  { Income, 4000, "fees" }, { Income, 4100, "bar" }, { Income, 4200, "gifts" },
  { Expense, 5000, "rent", 1300000 }, { Expense, 5100, "goods", 2500000 }, { Expense, 5200, "travel", 300000 },
  { Expense, 5300, "coaches" } } do
  books:open(def[1].new(def[2], def[3], def[4]))
end

local seed = 555
local function random(lo, hi)
  seed = (seed * 48271) % 2147483647
  return lo + seed % (hi - lo + 1)
end

local statement = {}
books:post("2000-01-01", "opening", 1100, 900000, 1000, 50000, 2900, -950000)
for year = 2001, 2000 + YEARS do
  local warnings = 0
  for month = 1, 12 do
    for day = 1, 28 do
      local date = string.format("%04d-%02d-%02d", year, month, day)
      local sale = random(2000, 9000)
      local tax = math.floor(sale * 19 / 119)
      books:try(date, "bar sales", 1000, sale, 4100, tax - sale, 2100, -tax)
      books:try(date, "drinks used", 5100, math.floor(sale / 3), 1200, -math.floor(sale / 3))
      if day % 7 == 1 then
        local buy = random(9000, 26000)
        books:try(date, "delivery", 1200, buy, 2000, -buy)
        books:try(date, "cash to bank", 1100, 20000, 1000, -20000)
      end
      if random(1, 9) == 1 then
        books:try(date, "away match", 5200, random(500, 15000), 1000, -random(500, 15000))
      end
      if random(1, 40) == 1 then books:try(date, "typing error", 1010, 500, 1000, -500) end
      if random(1, 30) == 1 then books:try(date, "gift", 1100, 7500, 4200, -7500) end
    end
    local date = string.format("%04d-%02d-28", year, month)
    books:try(date, "fees due", 1300, 310000, 4000, -310000)
    local paid = random(250000, 330000)
    books:try(date, "fees paid", 1100, paid, 1300, -paid)
    books:try(date, "rent", 5000, 95000, 1100, -95000)
    books:try(date, "coaches", 5300, 160000, 1100, -160000)
    local owed = books.byCode[2000]:balance()
    if owed > 0 then books:try(date, "pay suppliers", 2000, owed, 1100, -owed) end
    local due = books.byCode[2100]:balance()
    if month % 3 == 0 then books:try(date, "tax", 2100, due, 1100, -due) end
  end
  for _, a in ipairs(books.accounts) do
    if a.overBudget and a:overBudget() then warnings = warnings + 1 end
  end
  local profit = books:totals("income", 0) - books:totals("expense", 0)
  books:closeYear(year .. "-12-31")
  statement[#statement + 1] = { year = year, profit = profit, warnings = warnings }
end

local sum = 0
for i, s in ipairs(statement) do
  if i == 1 or i == #statement then
    print(string.format("%d profit %12s, %d budgets exceeded", s.year, money(s.profit), s.warnings))
  end
  sum = (sum * 7 + s.profit + s.warnings) % 1000000007
end
for _, a in ipairs(books.accounts) do
  for _, e in ipairs(a.entries) do
    sum = (sum * 3 + math.abs(e.amount) + #e.text + e.date:byte(-1)) % 1000000007
  end
end
local d, c = books:trialBalance()
print(string.format("bank %s, capital %s, trial balance %s", money(books.byCode[1100]:balance()),
  money(books.byCode[2900]:balance()), d == c and "agrees" or "WRONG"))
print(string.format("%d bookings, refused: %d overdrawn, %d unknown account, %d unbalanced", #books.journal,
  books.refused["overdrawn"] or 0, books.refused["no account"] or 0, books.refused["unbalanced"] or 0))
print(string.format("checksum %d", sum))
