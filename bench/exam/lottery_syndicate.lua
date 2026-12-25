--@ numeric small=1
-- An office syndicate plays a 6 of 45 lottery with a bonus ball: buys a wheel of
-- tickets, draws every week, shares the prizes, and compares with the exact odds.

local WEEKS = tonumber(arg and arg[1]) or 3400
local BALLS, PICK = 45, 6

local Rng = {}
Rng.__index = Rng
function Rng.new(seed) return setmetatable({ s = seed }, Rng) end
function Rng:next(n)
  self.s = (self.s * 16807 + 11) % 2147483647
  return math.floor(self.s / 2147483647 * n) + 1
end

local function choose(n, k)
  if k < 0 or k > n then return 0 end
  local r = 1
  for i = 1, k do r = r * (n - k + i) / i end
  return math.floor(r + 0.5)
end

local function drawNumbers(rng, count)
  local drum = {}
  for i = 1, BALLS do drum[i] = i end
  local out = {}
  for i = 1, count do
    local j = rng:next(#drum)
    out[i] = drum[j]
    drum[j] = drum[#drum]
    drum[#drum] = nil
  end
  return out
end

-- all k-subsets of a list
local function combinations(list, k)
  local result, pick = {}, {}
  local function go(from, depth)
    if depth > k then
      local c = {}
      for i = 1, k do c[i] = pick[i] end
      result[#result + 1] = c
      return
    end
    for i = from, #list - (k - depth) do
      pick[depth] = list[i]
      go(i + 1, depth + 1)
    end
  end
  go(1, 1)
  return result
end

local function common(a, b)
  local n = 0
  local i, j = 1, 1
  while i <= #a and j <= #b do
    if a[i] == b[j] then
      n = n + 1
      i, j = i + 1, j + 1
    elseif a[i] < b[j] then
      i = i + 1
    else
      j = j + 1
    end
  end
  return n
end

-- greedy abbreviated wheel: every 4 of the chosen numbers sit together on a ticket
local function buildWheel(numbers, guarantee)
  local tickets = combinations(numbers, PICK)
  local targets = combinations(numbers, guarantee)
  local covered, left = {}, #targets
  local wheel = {}
  while left > 0 do
    local best, bestGain = nil, 0
    for t = 1, #tickets do
      local gain = 0
      for i = 1, #targets do
        if not covered[i] and common(tickets[t], targets[i]) == guarantee then gain = gain + 1 end
      end
      if gain > bestGain then best, bestGain = tickets[t], gain end
    end
    for i = 1, #targets do
      if not covered[i] and common(best, targets[i]) == guarantee then
        covered[i] = true
        left = left - 1
      end
    end
    wheel[#wheel + 1] = best
  end
  return wheel
end

local tiers = {
  { name = "6",   hits = 6, bonus = false, share = 0.40 },
  { name = "5+1", hits = 5, bonus = true,  share = 0.08 },
  { name = "5",   hits = 5, bonus = false, share = 0.10 },
  { name = "4",   hits = 4, bonus = false, share = 0.17 },
  { name = "3",   hits = 3, bonus = false, share = 0.25 },
}

local function tierOf(hits, bonus)
  for i, t in ipairs(tiers) do
    if hits == t.hits and (not t.bonus or bonus) then return i end
  end
end

local function probability(i)
  local t = tiers[i]
  local ways = choose(PICK, t.hits) * choose(BALLS - PICK, PICK - t.hits)
  if t.hits == 5 then
    ways = t.bonus and PICK or PICK * (BALLS - PICK - 1)
  end
  return ways / choose(BALLS, PICK)
end

local rng = Rng.new(20031)
local favourites = drawNumbers(rng, 9)
table.sort(favourites)
local wheel = buildWheel(favourites, 4)

local members = { { name = "Ines", parts = 3 }, { name = "Tom", parts = 1 }, { name = "Bea", parts = 2 }, { name = "Olu", parts = 2 } }
local allParts = 0
for _, m in ipairs(members) do allParts = allParts + m.parts; m.won = 0 end

local wins, freq, jackpot, spent, best = {}, {}, 0, 0, 0
for i = 1, #tiers do wins[i] = 0 end
for i = 1, BALLS do freq[i] = 0 end

local quick = {}
for i = 1, 40 do quick[i] = {} end
local PRICE = 2
for week = 1, WEEKS do
  local sales = 400000 + 1000 * rng:next(200)
  local pool = sales * PRICE * 0.5
  jackpot = jackpot + pool * tiers[1].share

  local draw = drawNumbers(rng, PICK + 1)
  local bonus = table.remove(draw)
  table.sort(draw)
  for _, b in ipairs(draw) do freq[b] = freq[b] + 1 end

  for i = 1, #quick do
    quick[i] = drawNumbers(rng, PICK)
    table.sort(quick[i])
  end

  local prize = 0
  local function check(ticket)
    spent = spent + PRICE
    local hasBonus = false
    for i = 1, #ticket do
      if ticket[i] == bonus then hasBonus = true end
    end
    local tier = tierOf(common(ticket, draw), hasBonus)
    if tier then
      wins[tier] = wins[tier] + 1
      if tier == 1 then
        prize = prize + jackpot
        jackpot = 0
      else
        prize = prize + pool * tiers[tier].share / math.max(1, sales * probability(tier))
      end
    end
  end
  for _, t in ipairs(wheel) do check(t) end
  for _, t in ipairs(quick) do check(t) end
  best = math.max(best, prize)
  for _, m in ipairs(members) do m.won = m.won + prize * m.parts / allParts end
end

local plays = WEEKS * (#wheel + #quick)
local sum = 0
for i, t in ipairs(tiers) do
  print(string.format("match %-3s  %6d wins, expected %10.3f", t.name, wins[i], plays * probability(i)))
  sum = sum + wins[i] * i * 31
end
local chi = 0
for i = 1, BALLS do
  local e = WEEKS * PICK / BALLS
  chi = chi + (freq[i] - e) ^ 2 / e
end
for _, m in ipairs(members) do sum = sum + m.won end
print(string.format("wheel of %d tickets, spent %d, best week %.2f, chi2 %.4f", #wheel, spent, best, chi))
print(string.format("checksum %.6f", sum + chi))
