--@ numeric small=1
-- Least-squares fit of a gamma-ray spectrum: three Gaussian peaks on a
-- sloping background, Levenberg-Marquardt with a numerical Jacobian.  Fits N
-- synthetic spectra with different noise.
-- Check: the mean of the fitted parameters over the spectra must agree with
-- the true ones, and chi^2 per degree of freedom must be about 1.

local N = tonumber(arg and arg[1]) or 88

local seed = 20011
local function uniform()
  seed = (seed * 16807) % 2147483647
  return seed / 2147483647
end
local function gaussian()
  return math.sqrt(-2 * math.log(uniform())) * math.cos(2 * math.pi * uniform())
end

local function map(t, f)
  local r = {}
  for i, v in ipairs(t) do r[i] = f(v, i) end
  return r
end
local function sum(t, f)
  local s = 0
  for i, v in ipairs(t) do s = s + f(v, i) end
  return s
end

-- p = { offset, slope, area1, centre1, sigma1, area2, ... }
local function model(p, x)
  local y = p[1] + p[2] * x
  for k = 3, #p, 3 do
    local z = (x - p[k + 1]) / p[k + 2]
    y = y + p[k] / (p[k + 2] * math.sqrt(2 * math.pi)) * math.exp(-0.5 * z * z)
  end
  return y
end

local function solve(A, b)
  local n = #b
  for k = 1, n do
    local piv = k
    for i = k + 1, n do
      if math.abs(A[i][k]) > math.abs(A[piv][k]) then piv = i end
    end
    A[k], A[piv], b[k], b[piv] = A[piv], A[k], b[piv], b[k]
    for i = k + 1, n do
      local f = A[i][k] / A[k][k]
      for j = k, n do A[i][j] = A[i][j] - f * A[k][j] end
      b[i] = b[i] - f * b[k]
    end
  end
  local x = {}
  for i = n, 1, -1 do
    local s = b[i]
    for j = i + 1, n do s = s - A[i][j] * x[j] end
    x[i] = s / A[i][i]
  end
  return x
end

local function levmar(f, data, p0)
  local p = map(p0, function(v) return v end)
  local np = #p
  local function chi2(q)
    return sum(data, function(d) return ((d.y - f(q, d.x)) / d.s) ^ 2 end)
  end
  local lambda, best = 1e-3, chi2(p)
  local iterations = 0
  repeat
    iterations = iterations + 1
    -- residuals and Jacobian, weighted
    local base = map(data, function(d) return f(p, d.x) end)
    local J = {}
    for k = 1, np do
      local old = p[k]
      local h = 1e-6 * math.max(math.abs(old), 1e-3)
      p[k] = old + h
      J[k] = map(data, function(d, i) return (f(p, d.x) - base[i]) / (h * d.s) end)
      p[k] = old
    end
    local r = map(data, function(d, i) return (d.y - base[i]) / d.s end)
    local JTJ, JTr = {}, {}
    for i = 1, np do
      JTJ[i] = {}
      for j = 1, i do
        local Jj = J[j]
        JTJ[i][j] = sum(J[i], function(v, n) return v * Jj[n] end)
        JTJ[j][i] = JTJ[i][j]
      end
      JTr[i] = sum(J[i], function(v, n) return v * r[n] end)
    end
    -- try steps until one goes down
    local gain
    repeat
      local A = map(JTJ, function(row, i)
        return map(row, function(v, j) return i == j and v * (1 + lambda) or v end)
      end)
      local step = solve(A, map(JTr, function(v) return v end))
      local q = map(p, function(v, i) return v + step[i] end)
      local c = chi2(q)
      gain = best - c
      if gain >= 0 then
        p, best = q, c
        lambda = lambda / 10
      else
        lambda = lambda * 10
      end
    until gain >= 0 or lambda > 1e8
  until gain < 1e-6 * best or iterations >= 30
  return p, best, iterations
end

local truth = { 40, -0.12, 900, 62, 3.1, 450, 74, 3.4, 1500, 131, 4.2 }
local guess = { 30, 0, 700, 60, 4, 700, 76, 4, 1000, 128, 5 }

local mean = map(truth, function() return 0 end)
local chisum, itsum = 0, 0
for _ = 1, N do
  local data = {}
  for ch = 1, 200 do
    local y = model(truth, ch)
    local s = math.sqrt(y)
    data[ch] = { x = ch, y = y + s * gaussian(), s = s }
  end
  local p, chi, its = levmar(model, data, guess)
  mean = map(mean, function(m, i) return m + p[i] / N end)
  chisum = chisum + chi / (#data - #p)
  itsum = itsum + its
end

for _, k in ipairs { 4, 7, 10 } do
  assert(math.abs(mean[k] - truth[k]) < 1.5, "peak in the wrong place")
end
assert(math.abs(chisum / N - 1) < 0.35, "bad chi^2")
print(string.format("peak_fit c1=%.6f c2=%.6f c3=%.6f area3=%.4f chi2=%.7f iterations=%d",
  mean[4], mean[7], mean[10], mean[9], chisum / N, itsum))
