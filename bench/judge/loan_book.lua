--@ numeric small=16
-- Values a book of mortgages: amortisation schedules with prepayment and
-- default assumptions, then price, yield, duration under several rate scenarios.

local count = tonumber(arg and arg[1]) or 640

local seed = 20011
local function rnd()
  seed = (seed * 16807) % 2147483647
  return seed / 2147483647
end

local function makeLoan(id)
  local terms = { 120, 180, 240, 360 }
  local loan = {
    id = id,
    principal = 50000 + math.floor(rnd() * 400) * 1000,
    rate = 0.03 + math.floor(rnd() * 32) * 0.00125,
    months = terms[1 + math.floor(rnd() * 4)],
    score = 580 + math.floor(rnd() * 250),
    seasoning = math.floor(rnd() * 48),
  }
  if rnd() < 0.2 then loan.balloon = 60 + 12 * math.floor(rnd() * 4) end
  return loan
end

local function payment(principal, monthlyRate, n)
  if monthlyRate == 0 then return principal / n end
  return principal * monthlyRate / (1 - (1 + monthlyRate) ^ -n)
end

-- monthly survival assumptions
local function prepaySpeed(loan, month, market)
  local incentive = loan.rate - market
  local cpr = 0.06
  if incentive > 0.02 then
    cpr = 0.35
  elseif incentive > 0 then
    cpr = 0.06 + incentive * 14.5
  end
  local age = loan.seasoning + month
  if age < 30 then cpr = cpr * age / 30 end
  return 1 - (1 - cpr) ^ (1 / 12)
end

local function defaultRate(loan, month)
  local base = 0.0002
  if loan.score < 640 then
    base = 0.0011
  elseif loan.score < 720 then
    base = 0.0005
  end
  if month > 60 then base = base * 0.5 end
  return base
end

local function projectCashflows(loan, market)
  local flows = {}
  local r = loan.rate / 12
  local balance = loan.principal
  local lost, interestTotal = 0, 0
  for m = 1, loan.months do
    if balance < 0.01 then break end
    local due = payment(balance, r, loan.months - m + 1)
    local interest = balance * r
    local scheduled = due - interest
    local defaulted = balance * defaultRate(loan, m)
    local remaining = balance - scheduled - defaulted
    local prepaid = remaining * prepaySpeed(loan, m, market)
    if loan.balloon == m then prepaid = remaining end
    local recovery = defaulted * 0.6
    lost = lost + defaulted - recovery
    interestTotal = interestTotal + interest
    flows[m] = interest + scheduled + prepaid + recovery
    balance = remaining - prepaid
  end
  return flows, lost, interestTotal
end

local function presentValue(flows, annual)
  local d = 1 / (1 + annual / 12)
  local pv, weighted, f = 0, 0, 1
  for m, amount in ipairs(flows) do
    f = f * d
    pv = pv + amount * f
    weighted = weighted + amount * f * m
  end
  return pv, weighted / pv / 12
end

local function yieldFor(flows, price)
  local lo, hi = -0.05, 0.5
  for _ = 1, 40 do
    local mid = (lo + hi) / 2
    if presentValue(flows, mid) > price then lo = mid else hi = mid end
    if hi - lo < 1e-9 then break end
  end
  return (lo + hi) / 2
end

local loans = {}
for i = 1, count do loans[i] = makeLoan(i) end

local scenarios = {
  { name = "base", market = 0.045 },
  { name = "up 200", market = 0.065 },
  { name = "down 200", market = 0.025 },
}

local grand = 0
for _, sc in ipairs(scenarios) do
  local totals = { value = 0, face = 0, loss = 0, dur = 0, yield = 0 }
  for _, loan in ipairs(loans) do
    local flows, lost = projectCashflows(loan, sc.market)
    local spread = loan.score < 640 and 0.02 or 0.008
    local pv, duration = presentValue(flows, sc.market + spread)
    local y = yieldFor(flows, loan.principal * 0.985)
    totals.value = totals.value + pv
    totals.face = totals.face + loan.principal
    totals.loss = totals.loss + lost
    totals.dur = totals.dur + duration * pv
    totals.yield = totals.yield + y * loan.principal
  end
  print(string.format("%-9s price=%.4f duration=%.4f yield=%.5f loss=%.2f", sc.name,
    100 * totals.value / totals.face, totals.dur / totals.value,
    totals.yield / totals.face, totals.loss))
  grand = grand + totals.value + totals.loss
end
print(string.format("book %d loans, checksum %.4f", count, grand))
