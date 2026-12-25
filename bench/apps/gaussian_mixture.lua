--@ numeric small=60
-- Clusters in measurements: fits mixtures of 1 to 5 normal distributions
-- with full covariance matrices by the EM algorithm (started by k-means++),
-- chooses the number of components by the BIC and compares the result with
-- the distributions the sample was drawn from.
-- Usage: gaussian_mixture.lua [sample size]

local N = tonumber(arg and arg[1]) or 2600
local DIM = 3

local function generator(seed)
  local s, spare = seed, nil
  local self = {}
  function self.uniform()
    s = s * 16807 % 2147483647
    return s / 2147483647
  end
  function self.normal()
    if spare then
      local r = spare
      spare = nil
      return r
    end
    local u, v = self.uniform(), self.uniform()
    local r, phi = math.sqrt(-2 * math.log(u)), 2 * math.pi * v
    spare = r * math.sin(phi)
    return r * math.cos(phi)
  end
  return self
end

local function matrix(f)
  local m = {}
  for i = 1, DIM do
    m[i] = {}
    for j = 1, DIM do m[i][j] = f and f(i, j) or 0 end
  end
  return m
end

local function cholesky(a)
  local l = matrix()
  for i = 1, DIM do
    for j = 1, i do
      local s = a[i][j]
      for k = 1, j - 1 do s = s - l[i][k] * l[j][k] end
      if i == j then
        if s <= 0 then error("covariance matrix is not positive definite") end
        l[i][i] = math.sqrt(s)
      else
        l[i][j] = s / l[j][j]
      end
    end
  end
  return l
end

-- Returns a function for the logarithm of weight * density.
local function log_density(weight, mean, cov)
  local l = cholesky(cov)
  local const = math.log(weight) - DIM / 2 * math.log(2 * math.pi)
  for i = 1, DIM do const = const - math.log(l[i][i]) end
  local y = {}
  return function(x)
    local q = 0
    for i = 1, DIM do
      local s, row = x[i] - mean[i], l[i]
      for k = 1, i - 1 do s = s - row[k] * y[k] end
      s = s / row[i]
      y[i] = s
      q = q + s * s
    end
    return const - 0.5 * q
  end
end

local truth = {
  { weight = 0.45, mean = { 0, 0, 0 }, cov = { { 1.0, 0.5, 0.1 }, { 0.5, 1.2, 0.0 }, { 0.1, 0.0, 0.6 } } },
  { weight = 0.30, mean = { 5, 1, -2 }, cov = { { 0.8, -0.3, 0.0 }, { -0.3, 0.9, 0.2 }, { 0.0, 0.2, 1.5 } } },
  { weight = 0.25, mean = { 1, 6, 3 }, cov = { { 2.0, 0.6, 0.5 }, { 0.6, 1.0, 0.1 }, { 0.5, 0.1, 0.7 } } },
}

local function draw_sample(n, rnd)
  local factors = {}
  for c, t in ipairs(truth) do factors[c] = cholesky(t.cov) end
  local data = {}
  for i = 1, n do
    local u, c = rnd.uniform(), 1
    while c < #truth and u > truth[c].weight do
      u = u - truth[c].weight
      c = c + 1
    end
    local e = { rnd.normal(), rnd.normal(), rnd.normal() }
    local x = {}
    for j = 1, DIM do
      x[j] = truth[c].mean[j]
      for k = 1, j do x[j] = x[j] + factors[c][j][k] * e[k] end
    end
    data[i] = x
  end
  return data
end

local function distance2(a, b)
  local s = 0
  for j = 1, DIM do s = s + (a[j] - b[j]) ^ 2 end
  return s
end

local function seeds(data, k, rnd)
  local centres = { data[1 + math.floor(rnd.uniform() * #data)] }
  local near = {}
  for i = 1, #data do near[i] = math.huge end
  while #centres < k do
    local total = 0
    for i, x in ipairs(data) do
      near[i] = math.min(near[i], distance2(x, centres[#centres]))
      total = total + near[i]
    end
    local u, pick = rnd.uniform() * total, #data
    for i = 1, #data do
      u = u - near[i]
      if u <= 0 then pick = i; break end
    end
    centres[#centres + 1] = data[pick]
  end
  return centres
end

-- New components from the share resp[c][i] that component c has in point i.
local function maximize(data, resp)
  local model = {}
  for c, r in ipairs(resp) do
    local total, mean = 0, { 0, 0, 0 }
    for i, x in ipairs(data) do
      total = total + r[i]
      for j = 1, DIM do mean[j] = mean[j] + r[i] * x[j] end
    end
    for j = 1, DIM do mean[j] = mean[j] / total end
    local cov = matrix()
    for i, x in ipairs(data) do
      local w = r[i]
      for j = 1, DIM do
        local d = w * (x[j] - mean[j])
        local row = cov[j]
        for k = 1, j do row[k] = row[k] + d * (x[k] - mean[k]) end
      end
    end
    for j = 1, DIM do
      for k = 1, j do
        cov[j][k] = cov[j][k] / total
        cov[k][j] = cov[j][k]
      end
      cov[j][j] = cov[j][j] + 1e-6
    end
    model[c] = { weight = total / #data, mean = mean, cov = cov }
  end
  return model
end

local function expectation(data, model, resp)
  local density = {}
  for c, m in ipairs(model) do density[c] = log_density(m.weight, m.mean, m.cov) end
  local loglik, k, lp = 0, #model, {}
  for i, x in ipairs(data) do
    local top = -math.huge
    for c = 1, k do
      lp[c] = density[c](x)
      if lp[c] > top then top = lp[c] end
    end
    local sum = 0
    for c = 1, k do
      lp[c] = math.exp(lp[c] - top)
      sum = sum + lp[c]
    end
    for c = 1, k do resp[c][i] = lp[c] / sum end
    loglik = loglik + top + math.log(sum)
  end
  return loglik
end

local function fit(data, k, rnd)
  local centres = seeds(data, k, rnd)
  local resp = {}
  for c = 1, k do resp[c] = {} end
  for i, x in ipairs(data) do
    local best, near = 1, math.huge
    for c = 1, k do
      local d = distance2(x, centres[c])
      if d < near then best, near = c, d end
    end
    for c = 1, k do resp[c][i] = c == best and 0.95 or 0.05 / k end
  end
  local model, before, steps = nil, -math.huge, 0
  repeat
    steps = steps + 1
    model = maximize(data, resp)
    local now = expectation(data, model, resp)
    -- the ridge on the diagonal can cost a trifle
    if now < before - 1e-3 then error("the likelihood fell") end
    local gain = now - before
    before = now
  until gain < 1e-4 * #data / 1000 or steps >= 40
  local parameters = k - 1 + k * DIM + k * DIM * (DIM + 1) / 2
  return { model = model, k = k, steps = steps, loglik = before,
           bic = parameters * math.log(#data) - 2 * before }
end

local rnd = generator(20240229)
local data = draw_sample(N, rnd)
local best
for k = 1, 5 do
  local f = fit(data, k, rnd)
  print(string.format("k=%d  steps %3d  log-likelihood %14.4f  BIC %13.4f", k, f.steps, f.loglik, f.bic))
  if not best or f.bic < best.bic then best = f end
end

table.sort(best.model, function(a, b) return a.mean[1] < b.mean[1] end)
local total = 0
for _, m in ipairs(best.model) do
  total = total + m.weight
  local origin, dist = 0, math.huge
  for c, t in ipairs(truth) do
    local d = distance2(m.mean, t.mean)
    if d < dist then origin, dist = c, d end
  end
  print(string.format("weight %.4f  mean (%.4f %.4f %.4f)  variances (%.4f %.4f %.4f)  from %d, off by %.4f",
    m.weight, m.mean[1], m.mean[2], m.mean[3], m.cov[1][1], m.cov[2][2], m.cov[3][3], origin,
    math.sqrt(dist)))
end
if math.abs(total - 1) > 1e-9 then error("weights do not add up to 1") end
if N >= 500 and best.k ~= #truth then error("wrong number of components") end
