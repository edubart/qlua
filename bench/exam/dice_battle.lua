--@ numeric small=1
-- Balance sheet for a tabletop war game: exact damage distributions of dice pools,
-- duels solved as Markov chains, and point costs adjusted until the units are fair.

local ROUNDS = tonumber(arg and arg[1]) or 7

-- A distribution is an array from value 0 upwards: p[1] is the chance of 0
local Dist = {}
Dist.__index = Dist

function Dist.constant(n)
  local d = setmetatable({}, Dist)
  for i = 0, n do d[i + 1] = 0 end
  d[n + 1] = 1
  return d
end

function Dist.die(sides)
  local d = setmetatable({ 0 }, Dist)
  for i = 1, sides do d[i + 1] = 1 / sides end
  return d
end

function Dist.__add(a, b)
  local r = setmetatable({}, Dist)
  for i = 1, #a + #b - 1 do r[i] = 0 end
  for i = 1, #a do
    local pa = a[i]
    if pa > 0 then
      for j = 1, #b do r[i + j - 1] = r[i + j - 1] + pa * b[j] end
    end
  end
  return r
end

function Dist:mean()
  local m = 0
  for i = 1, #self do m = m + (i - 1) * self[i] end
  return m
end

function Dist:times(n)
  local r = Dist.constant(0)
  for _ = 1, n do r = r + self end
  return r
end

function Dist:reduce(armour)
  local r = setmetatable({ 0 }, Dist)
  for i = 1, #self do
    local v = math.max(0, i - 1 - armour)
    r[v + 1] = (r[v + 1] or 0) + self[i]
  end
  return r
end

function Dist:mix(p, otherwise)
  local r = setmetatable({}, Dist)
  for i = 1, math.max(#self, #otherwise) do
    r[i] = p * (self[i] or 0) + (1 - p) * (otherwise[i] or 0)
  end
  return r
end

local function parseDice(text)
  local n, sides, bonus = text:match("^(%d+)d(%d+)%+?(%d*)$")
  local d = Dist.die(tonumber(sides)):times(tonumber(n))
  if bonus ~= "" then d = d + Dist.constant(tonumber(bonus)) end
  return d
end

local units = {
  { name = "Pikemen",   dice = "2d6",   hit = 4, attacks = 2, armour = 3, hp = 24, speed = 2, cost = 10 },
  { name = "Raiders",   dice = "1d8+2", hit = 3, attacks = 3, armour = 1, hp = 20, speed = 4, cost = 10 },
  { name = "Ogre",      dice = "3d6+1", hit = 4, attacks = 1, armour = 2, hp = 38, speed = 1, cost = 10 },
  { name = "Archers",   dice = "1d6",   hit = 3, attacks = 4, armour = 0, hp = 18, speed = 5, cost = 10 },
  { name = "Knights",   dice = "2d8",   hit = 3, attacks = 2, armour = 4, hp = 26, speed = 3, cost = 10 },
  { name = "Alchemist", dice = "4d4",   hit = 5, attacks = 2, armour = 1, hp = 22, speed = 3, cost = 10 },
}

-- damage done in one turn against a given armour
local function volley(unit, armour)
  local p = (7 - unit.hit) / 6
  local wound = parseDice(unit.dice):reduce(armour)
  -- one hit in six is critical and ignores armour
  local crit = parseDice(unit.dice)
  local single = crit:mix(1 / 6, wound):mix(p, Dist.constant(0))
  return single:times(unit.attacks)
end

-- chance that the first unit wins, who strikes first being given
local function duel(da, db, hpA, hpB)
  -- win[a][b]: a is about to strike, with a and b hit points left
  local missA, missB = da[1], db[1]
  local loop = 1 - missA * missB
  local first, second = {}, {}
  for a = 1, hpA do first[a], second[a] = {}, {} end
  for a = 1, hpA do
    for b = 1, hpB do
      -- damaging branches lead to states which are solved already
      local x = 0
      for k = 2, #da do
        if k - 1 >= b then x = x + da[k] else x = x + da[k] * second[a][b - k + 1] end
      end
      local y = 0
      for k = 2, #db do
        if k - 1 < a then y = y + db[k] * first[a - k + 1][b] end
      end
      local f = (x + missA * y) / loop
      first[a][b] = f
      second[a][b] = y + missB * f
    end
  end
  return first[hpA][hpB], second[hpA][hpB]
end

local function versus(a, b, sizeA, sizeB)
  local da, db = volley(a, b.armour), volley(b, a.armour)
  local first, second = duel(da, db, sizeA, sizeB)
  if a.speed > b.speed then return first end
  if a.speed < b.speed then return second end
  return (first + second) / 2
end

local function budgetHp(unit, budget)
  return math.max(1, math.floor(unit.hp * budget / unit.cost + 0.5))
end

local function balance()
  local worst = 0
  local scores = {}
  for i, a in ipairs(units) do
    local s = 0
    for j, b in ipairs(units) do
      if i ~= j then s = s + versus(a, b, budgetHp(a, 20), budgetHp(b, 20)) end
    end
    scores[i] = s / (#units - 1)
    worst = math.max(worst, math.abs(scores[i] - 0.5))
  end
  for i, u in ipairs(units) do
    u.cost = u.cost * (1 + 0.35 * (scores[i] - 0.5))
    u.score = scores[i]
  end
  return worst
end

local before, after = balance(), 0
for _ = 2, ROUNDS do after = balance() end
print(string.format("largest imbalance %.4f before, %.4f after", before, after))
table.sort(units, function(a, b) return a.cost > b.cost end)
local sum = 0
for i, u in ipairs(units) do
  print(string.format("%-10s cost %.3f  wins %.3f  damage %.3f", u.name, u.cost, u.score, volley(u, 2):mean()))
  sum = sum + u.cost * i + u.score * 100
end
print(string.format("checksum %.6f", sum))
