--@ numeric small=6
-- Batch reactor simulation: reactions are parsed from text, turned into rate
-- records and integrated with an adaptive Runge-Kutta scheme over temperatures.

local runs = tonumber(arg and arg[1]) or 320

local mechanism = [[
A + B -> C        ; 4.0e6  42000
C -> A + B        ; 9.0e7  61000
C + B -> D        ; 2.5e6  45000
D -> E + F        ; 7.0e8  68000
A + F -> G        ; 1.2e5  38000
G + G -> H        ; 3.0e5  41000
E + G -> C + F    ; 8.0e4  36000
]]

local R = 8.314462

local function parseMechanism(text)
  local species, index, reactions = {}, {}, {}
  local function idOf(name)
    if not index[name] then
      species[#species + 1] = name
      index[name] = #species
    end
    return index[name]
  end
  local function side(str)
    local ids = {}
    for name in str:gmatch("%a+") do ids[#ids + 1] = idOf(name) end
    return ids
  end
  for line in text:gmatch("[^\n]+") do
    local left, right, a, ea = line:match("^(.-)%->(.-);%s*(%S+)%s+(%S+)")
    reactions[#reactions + 1] = {
      reactants = side(left), products = side(right), A = tonumber(a), Ea = tonumber(ea),
    }
  end
  return species, reactions
end

local species, reactions = parseMechanism(mechanism)
local NS = #species

local function setTemperature(T)
  for _, r in ipairs(reactions) do r.k = r.A * math.exp(-r.Ea / (R * T)) end
end

local evaluations = 0
local function derivative(c)
  evaluations = evaluations + 1
  local d = {}
  for i = 1, NS do d[i] = 0 end
  for _, r in ipairs(reactions) do
    local rate = r.k
    for _, id in ipairs(r.reactants) do rate = rate * c[id] end
    for _, id in ipairs(r.reactants) do d[id] = d[id] - rate end
    for _, id in ipairs(r.products) do d[id] = d[id] + rate end
  end
  return d
end

-- Bogacki-Shampine 3(2)
local function combine(c, h, ...)
  local out = {}
  local terms = { ... }
  for i = 1, NS do
    local v = c[i]
    for t = 1, #terms, 2 do v = v + h * terms[t] * terms[t + 1][i] end
    out[i] = v
  end
  return out
end

local function integrate(c, tEnd, tol, observer)
  local t, h, steps, rejected = 0, 1e-3, 0, 0
  local k1 = derivative(c)
  while t < tEnd do
    if t + h > tEnd then h = tEnd - t end
    local k2 = derivative(combine(c, h, 0.5, k1))
    local k3 = derivative(combine(c, h, 0.75, k2))
    local new = combine(c, h, 2 / 9, k1, 1 / 3, k2, 4 / 9, k3)
    local k4 = derivative(new)
    local err = 0
    for i = 1, NS do
      local e = h * (-5 / 72 * k1[i] + k2[i] / 12 + k3[i] / 9 - k4[i] / 8)
      local scale = tol * (1e-3 + math.max(math.abs(c[i]), math.abs(new[i])))
      err = math.max(err, math.abs(e) / scale)
    end
    if err <= 1 then
      t, c, k1 = t + h, new, k4
      steps = steps + 1
      observer(t, c)
    else
      rejected = rejected + 1
    end
    local grow = 0.9 * (err + 1e-10) ^ (-1 / 3)
    h = h * math.min(4, math.max(0.2, grow))
  end
  return c, steps, rejected
end

local function initial()
  local c = {}
  for i = 1, NS do c[i] = 0 end
  c[1], c[2] = 1.0, 1.4
  return c
end

local summary = { steps = 0, rejected = 0, best = 0, bestT = 0, digest = 0 }
for run = 1, runs do
  local T = 320 + 60 * (run - 1) / math.max(1, runs - 1)
  setTemperature(T)
  local peak, peakTime = 0, 0
  local final, steps, rejected = integrate(initial(), 40, 1e-5, function(t, c)
    if c[4] > peak then peak, peakTime = c[4], t end
  end)
  summary.steps = summary.steps + steps
  summary.rejected = summary.rejected + rejected
  local yield = final[NS]
  if yield > summary.best then summary.best, summary.bestT = yield, T end
  for i, v in ipairs(final) do summary.digest = summary.digest + i * v end
  summary.digest = summary.digest + peak + peakTime * 1e-3
end

print("species " .. table.concat(species, " "))
print(string.format("best yield of %s %.6f at %.2f K", species[NS], summary.best, summary.bestT))
print(string.format("accepted %d rejected %d evaluations %d", summary.steps, summary.rejected, evaluations))
print(string.format("digest %.6f", summary.digest))
