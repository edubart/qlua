--@ numeric small=200
-- Monte Carlo valuation of path-dependent options.  A generator object gives
-- uniform and normal deviates, payoffs are closures, results are accumulated
-- in running-statistics objects.

local exp, log, sqrt, max = math.exp, math.log, math.sqrt, math.max

---------------------------------------------------------------- generator
local Random = {}
Random.__index = Random

-- L'Ecuyer's combined generator
function Random.new(seed)
  return setmetatable({ s1 = seed, s2 = seed + 1, spare = nil }, Random)
end

function Random:uniform()
  local s1 = self.s1 * 40014 % 2147483563
  local s2 = self.s2 * 40692 % 2147483399
  self.s1, self.s2 = s1, s2
  local z = s1 - s2
  if z < 1 then z = z + 2147483562 end
  return z / 2147483563
end

-- Marsaglia's polar method; every other call uses the saved deviate
function Random:normal()
  local spare = self.spare
  if spare then
    self.spare = nil
    return spare
  end
  local x, y, r
  repeat
    x, y = 2 * self:uniform() - 1, 2 * self:uniform() - 1
    r = x * x + y * y
  until r < 1 and r > 0
  local scale = sqrt(-2 * log(r) / r)
  self.spare = y * scale
  return x * scale
end

--------------------------------------------------------------- statistics
local Stats = {}
Stats.__index = Stats

function Stats.new() return setmetatable({ n = 0, mean = 0, m2 = 0 }, Stats) end

function Stats:add(x)
  self.n = self.n + 1
  local delta = x - self.mean
  self.mean = self.mean + delta / self.n
  self.m2 = self.m2 + delta * (x - self.mean)
end

function Stats:stderr() return sqrt(self.m2 / (self.n - 1) / self.n) end

------------------------------------------------------------------ payoffs
-- A payoff takes the price path and returns the amount paid at maturity.
local payoffs = {}

function payoffs.european(strike)
  return function(path) return max(path[#path] - strike, 0) end
end

function payoffs.asian(strike)
  return function(path)
    local sum = 0
    for i = 1, #path do sum = sum + path[i] end
    return max(sum / #path - strike, 0)
  end
end

function payoffs.lookback()
  return function(path)
    local low = path[1]
    for _, price in ipairs(path) do
      if price < low then low = price end
    end
    return path[#path] - low
  end
end

function payoffs.knockout(strike, barrier)
  local vanilla = payoffs.european(strike)
  return function(path)
    for i = 1, #path do
      if path[i] >= barrier then return 0 end
    end
    return vanilla(path)
  end
end

--------------------------------------------------------------- simulation
-- Fills two antithetic paths of a geometric Brownian motion
local function walk(rng, market, up, down)
  local dt = market.years / market.steps
  local drift = (market.rate - 0.5 * market.volatility ^ 2) * dt
  local diffusion = market.volatility * sqrt(dt)
  local a, b = market.spot, market.spot
  for i = 1, market.steps do
    local shock = diffusion * rng:normal()
    a = a * exp(drift + shock)
    b = b * exp(drift - shock)
    up[i], down[i] = a, b
  end
end

local function simulate(market, options, paths, seed)
  local rng = Random.new(seed)
  local up, down = {}, {}
  local discount = exp(-market.rate * market.years)
  for _, option in ipairs(options) do option.stats = Stats.new() end
  for _ = 1, paths do
    walk(rng, market, up, down)
    for _, option in ipairs(options) do
      local payoff = option.payoff
      option.stats:add(discount * 0.5 * (payoff(up) + payoff(down)))
    end
  end
end

local N = tonumber(arg and arg[1]) or 64000
local market = { spot = 100, rate = 0.03, volatility = 0.25, years = 1, steps = 50 }
local options = {
  { name = "european", payoff = payoffs.european(105) },
  { name = "asian", payoff = payoffs.asian(100) },
  { name = "lookback", payoff = payoffs.lookback() },
  { name = "knockout", payoff = payoffs.knockout(95, 130) },
}
simulate(market, options, N, 7654321)
local out = {}
for i, option in ipairs(options) do
  out[i] = string.format("%s=%.4f+-%.4f", option.name, option.stats.mean, option.stats:stderr())
end
print("montecarlo " .. table.concat(out, " "))
