--@ numeric small=1
-- Breeding program of a sheep flock: chromosomes with recombination, breeding values,
-- relationship matrix, inbreeding, and yearly selection of rams and ewes.

local YEARS = tonumber(arg and arg[1]) or 36
local CHROMOSOMES, LOCI = 5, 40
local EWES, RAMS = 60, 4

local rng = { state = 77001 }
function rng:uniform()
  self.state = (self.state * 48271) % 2147483647
  return self.state / 2147483647
end
function rng:normal()
  local u, v = self:uniform(), self:uniform()
  return math.sqrt(-2 * math.log(u)) * math.cos(2 * math.pi * v)
end

-- effect of each locus on fleece weight, a few of them large
local effects = {}
for c = 1, CHROMOSOMES do
  effects[c] = {}
  for l = 1, LOCI do
    local e = rng:normal() * 0.05
    if rng:uniform() < 0.05 then e = e * 6 end
    effects[c][l] = e
  end
end

local Animal = {}
Animal.__index = Animal
local pedigree = {}

function Animal.new(sire, dam, year)
  local a = setmetatable({ sire = sire, dam = dam, born = year, genome = {} }, Animal)
  pedigree[#pedigree + 1] = a
  a.id = #pedigree
  a.sex = rng:uniform() < 0.5 and "ram" or "ewe"
  return a
end

function Animal.founder()
  local a = Animal.new(nil, nil, 0)
  for c = 1, CHROMOSOMES do
    local pair = { {}, {} }
    for l = 1, LOCI do
      local freq = 0.15 + 0.7 * ((l * 7 + c * 3) % 10) / 10
      pair[1][l] = rng:uniform() < freq and 1 or 0
      pair[2][l] = rng:uniform() < freq and 1 or 0
    end
    a.genome[c] = pair
  end
  return a
end

-- one gamete: Haldane map, on average 1.2 crossovers in a chromosome
function Animal:gamete(c)
  local pair = self.genome[c]
  local strand = rng:uniform() < 0.5 and 1 or 2
  local out = {}
  local rate = 1.2 / LOCI
  for l = 1, LOCI do
    if rng:uniform() < rate then strand = 3 - strand end
    out[l] = pair[strand][l]
  end
  return out
end

function Animal.lamb(sire, dam, year)
  local a = Animal.new(sire, dam, year)
  for c = 1, CHROMOSOMES do
    a.genome[c] = { sire:gamete(c), dam:gamete(c) }
  end
  return a
end

function Animal:trueValue()
  local g = 0
  for c, pair in ipairs(self.genome) do
    local e, p, q = effects[c], pair[1], pair[2]
    for l = 1, LOCI do g = g + e[l] * (p[l] + q[l] - 1) end
  end
  return g
end

function Animal:heterozygosity()
  local n = 0
  for _, pair in ipairs(self.genome) do
    for l = 1, LOCI do
      if pair[1][l] ~= pair[2][l] then n = n + 1 end
    end
  end
  return n / (CHROMOSOMES * LOCI)
end

function Animal:weigh()
  self.value = self:trueValue()
  self.fleece = 4.2 + self.value + rng:normal() * 0.35
end

-- numerator relationship matrix by the tabular method, extended year by year
local A = {}
local function extendRelationship()
  for i = #A + 1, #pedigree do
    local animal = pedigree[i]
    local s, d = animal.sire, animal.dam
    local row = {}
    for j = 1, i - 1 do
      local v = 0
      if s then v = v + 0.5 * (s.id >= j and A[s.id][j] or A[j][s.id]) end
      if d then v = v + 0.5 * (d.id >= j and A[d.id][j] or A[j][d.id]) end
      row[j] = v
    end
    row[i] = 1
    if s and d then
      local hi, lo = math.max(s.id, d.id), math.min(s.id, d.id)
      row[i] = 1 + 0.5 * A[hi][lo]
    end
    A[i] = row
  end
end

-- index of own record, parents and the relatives' mean
local function estimate(animal, mean)
  local h2 = 0.35
  local own = h2 * (animal.fleece - mean)
  if not animal.sire then
    animal.ebv = own
    return
  end
  local parents = (animal.sire.ebv + animal.dam.ebv) / 2
  animal.ebv = parents + 0.8 * (own - h2 * parents)
end

local flock = {}
for i = 1, EWES + RAMS do
  flock[i] = Animal.founder()
  flock[i].sex = i <= RAMS and "ram" or "ewe"
  flock[i]:weigh()
  estimate(flock[i], 4.2)
end
extendRelationship()

local function better(a, b)
  if a.ebv ~= b.ebv then return a.ebv > b.ebv end
  return a.id < b.id
end

local function select(list, sex, count, year)
  local out = {}
  for _, a in ipairs(list) do
    if a.sex == sex and year - a.born < 6 then out[#out + 1] = a end
  end
  table.sort(out, better)
  while #out > count do table.remove(out) end
  return out
end

local check = 0
for year = 1, YEARS do
  local rams, ewes = select(flock, "ram", RAMS, year), select(flock, "ewe", EWES, year)
  local lambs = {}
  for _, ewe in ipairs(ewes) do
    -- the least related ram, better ones first
    local choice, least = nil, math.huge
    for rank, ram in ipairs(rams) do
      local hi, lo = math.max(ram.id, ewe.id), math.min(ram.id, ewe.id)
      local cost = A[hi][lo] + 0.03 * rank
      if cost < least then choice, least = ram, cost end
    end
    if choice then
      for _ = 1, rng:uniform() < 0.4 and 2 or 1 do
        lambs[#lambs + 1] = Animal.lamb(choice, ewe, year)
      end
    end
  end
  extendRelationship()
  local mean, value, inbreeding, het = 0, 0, 0, 0
  for _, l in ipairs(lambs) do
    l:weigh()
    mean = mean + l.fleece / #lambs
    value = value + l.value / #lambs
    inbreeding = inbreeding + (A[l.id][l.id] - 1) / #lambs
    het = het + l:heterozygosity() / #lambs
  end
  flock = {}
  for _, r in ipairs(rams) do flock[#flock + 1] = r end
  for _, e in ipairs(ewes) do flock[#flock + 1] = e end
  for _, l in ipairs(lambs) do
    estimate(l, 4.2)
    flock[#flock + 1] = l
  end
  check = check + mean * 10 + inbreeding * 1000 + het
  if year == 1 or year == YEARS then
    print(string.format("year %2d: %3d lambs, fleece %.4f, value %.4f, inbreeding %.5f, heterozygosity %.4f",
      year, #lambs, mean, value, inbreeding, het))
  end
end
print(string.format("%d animals, checksum %.6f", #pedigree, check))
