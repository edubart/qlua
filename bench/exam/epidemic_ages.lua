--@ numeric small=1
-- Age structured SEIR epidemic with vaccination, school closures and hospital load.
-- Integrated with Runge-Kutta, then the transmission rate is fitted to observed cases.

local CITIES = tonumber(arg and arg[1]) or 6

local groups = {
  { name = "0-14",  pop = 162000, hosp = 0.002, death = 0.00002, vacc = 0.0 },
  { name = "15-34", pop = 251000, hosp = 0.006, death = 0.0001,  vacc = 0.004 },
  { name = "35-59", pop = 338000, hosp = 0.020, death = 0.0012,  vacc = 0.007 },
  { name = "60-74", pop = 171000, hosp = 0.070, death = 0.0110,  vacc = 0.012 },
  { name = "75+",   pop = 82000,  hosp = 0.160, death = 0.0500,  vacc = 0.015 },
}
local G = #groups

local home = {
  { 2.1, 1.0, 1.9, 0.2, 0.1 }, { 0.7, 1.6, 1.0, 0.2, 0.1 }, { 1.0, 0.8, 1.5, 0.3, 0.2 },
  { 0.2, 0.3, 0.6, 1.1, 0.2 }, { 0.2, 0.3, 0.8, 0.5, 0.9 } }
local school = {
  { 6.5, 0.6, 0.6, 0.0, 0.0 }, { 0.4, 2.2, 0.3, 0.0, 0.0 }, { 0.3, 0.2, 0.2, 0.0, 0.0 },
  { 0.0, 0.0, 0.0, 0.0, 0.0 }, { 0.0, 0.0, 0.0, 0.0, 0.0 } }
local other = {
  { 1.4, 0.9, 1.1, 0.4, 0.1 }, { 0.6, 5.1, 4.0, 0.7, 0.2 }, { 0.5, 3.0, 5.2, 0.9, 0.3 },
  { 0.4, 1.0, 1.8, 1.6, 0.4 }, { 0.2, 0.6, 1.2, 0.8, 0.8 } }

-- compartments: S E I H R D, C counts the cumulative cases
local S, E, I, H, R, D, CC = 0, 1, 2, 3, 4, 5, 6
local NC = 7
local function at(c, g) return c * G + g end

local function initialState()
  local y = {}
  for g = 1, G do
    for c = 0, NC - 1 do y[at(c, g)] = 0 end
    y[at(S, g)] = groups[g].pop - 20
    y[at(I, g)] = 20
  end
  return y
end

local function contacts(t, policy)
  local closed = t >= policy.close and t < policy.close + policy.weeks * 7
  local ws = closed and 0.1 or 1
  local wo = closed and policy.distancing or 1
  local m = {}
  for a = 1, G do
    m[a] = {}
    for b = 1, G do
      m[a][b] = home[a][b] + ws * school[a][b] + wo * other[a][b]
    end
  end
  return m
end

local function derivative(t, y, dy, p)
  local m = p.matrix
  local season = 1 + 0.12 * math.cos(2 * math.pi * (t + 30) / 365)
  for a = 1, G do
    local grp = groups[a]
    local force = 0
    for b = 1, G do
      force = force + m[a][b] * y[at(I, b)] / groups[b].pop
    end
    force = force * p.beta * season
    local s, e, i, h = y[at(S, a)], y[at(E, a)], y[at(I, a)], y[at(H, a)]
    local vacc = t > p.policy.vaccine and grp.vacc * s or 0
    local infected = force * s
    local onset = e / 3.2
    local leaving = i / 5.0
    local discharged = h / 9.0
    dy[at(S, a)] = -infected - vacc
    dy[at(E, a)] = infected - onset
    dy[at(I, a)] = onset - leaving
    dy[at(H, a)] = leaving * grp.hosp - discharged
    dy[at(D, a)] = discharged * grp.death / grp.hosp
    dy[at(R, a)] = leaving * (1 - grp.hosp) + vacc + discharged * (1 - grp.death / grp.hosp)
    dy[at(CC, a)] = onset
  end
  return dy
end

local function rk4(t, y, h, p)
  local n = #y
  local function shifted(k, f)
    local z = {}
    for i = 1, n do z[i] = y[i] + k[i] * f end
    return z
  end
  local k1 = derivative(t, y, {}, p)
  local k2 = derivative(t + h / 2, shifted(k1, h / 2), {}, p)
  local k3 = derivative(t + h / 2, shifted(k2, h / 2), {}, p)
  local k4 = derivative(t + h, shifted(k3, h), {}, p)
  local out = {}
  for i = 1, n do out[i] = y[i] + h / 6 * (k1[i] + 2 * k2[i] + 2 * k3[i] + k4[i]) end
  return out
end

local function total(y, c)
  local sum = 0
  for g = 1, G do sum = sum + y[at(c, g)] end
  return sum
end

local function simulate(beta, policy, days)
  local y = initialState()
  local p = { beta = beta, policy = policy }
  local run = { daily = {}, peak = 0, peakDay = 0 }
  local before = 0
  for day = 0, days - 1 do
    p.matrix = contacts(day, policy)
    y = rk4(day, y, 0.5, p)
    y = rk4(day + 0.5, y, 0.5, p)
    local cum, beds = total(y, CC), total(y, H)
    run.daily[day + 1] = cum - before
    before = cum
    if beds > run.peak then run.peak, run.peakDay = beds, day end
  end
  run.cases, run.deaths, run.final = before, total(y, D), y
  return run
end

-- Observed series: a run with a hidden rate and reporting noise
local seed = 99
local function noise()
  seed = (seed * 48271) % 2147483647
  return seed / 2147483647 - 0.5
end
local truth = { close = 40, weeks = 6, distancing = 0.45, vaccine = 120 }
local reference = simulate(0.0263, truth, 100).daily

local function survey()
  local observed = {}
  for i, v in ipairs(reference) do
    observed[i] = v * (1 + 0.3 * noise())
  end
  return observed
end

local function misfit(beta, observed)
  local run = simulate(beta, truth, #observed)
  local sum = 0
  for i = 1, #observed do
    sum = sum + (math.sqrt(run.daily[i]) - math.sqrt(observed[i])) ^ 2
  end
  return sum
end

-- golden section search for the transmission rate
local function fit(observed, rounds)
  local lo, hi = 0.015, 0.045
  local ratio = (math.sqrt(5) - 1) / 2
  local x1, x2 = hi - ratio * (hi - lo), lo + ratio * (hi - lo)
  local f1, f2 = misfit(x1, observed), misfit(x2, observed)
  for _ = 1, rounds do
    if f1 < f2 then
      hi, x2, f2 = x2, x1, f1
      x1 = hi - ratio * (hi - lo)
      f1 = misfit(x1, observed)
    else
      lo, x1, f1 = x1, x2, f2
      x2 = lo + ratio * (hi - lo)
      f2 = misfit(x2, observed)
    end
  end
  return (lo + hi) / 2
end

local beta = 0
for _ = 1, CITIES do beta = beta + fit(survey(), 14) / CITIES end
print(string.format("fitted beta %.6f", beta))

local check = beta * 1000
for _, weeks in ipairs { 0, 4, 8, 12 } do
  local run = simulate(beta, { close = 35, weeks = weeks, distancing = 0.5, vaccine = 90 }, 200)
  print(string.format("closed %2d weeks: cases %10.1f deaths %8.2f peak beds %8.2f on day %d",
    weeks, run.cases, run.deaths, run.peak, run.peakDay))
  check = check + run.cases / 1000 + run.deaths + run.peak
end
print(string.format("checksum %.6f", check))
