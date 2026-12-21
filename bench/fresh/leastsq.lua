-- Multiple linear regression (ordinary least squares) on top of a small
-- matrix class: normal equations solved by a Cholesky factorization.

local Matrix = {}
Matrix.__index = Matrix

function Matrix.new(rows, cols)
  local m = setmetatable({ rows = rows, cols = cols }, Matrix)
  for i = 1, rows do
    local row = {}
    for j = 1, cols do row[j] = 0.0 end
    m[i] = row
  end
  return m
end

function Matrix.fromRows(rows)
  rows.rows, rows.cols = #rows, #rows[1]
  return setmetatable(rows, Matrix)
end

function Matrix:transpose()
  local t = Matrix.new(self.cols, self.rows)
  for i = 1, self.rows do
    local row = self[i]
    for j = 1, self.cols do t[j][i] = row[j] end
  end
  return t
end

function Matrix.__mul(a, b)
  if a.cols ~= b.rows then
    error(string.format("cannot multiply %dx%d by %dx%d", a.rows, a.cols, b.rows, b.cols))
  end
  local out = Matrix.new(a.rows, b.cols)
  for i = 1, a.rows do
    local ai, oi = a[i], out[i]
    for j = 1, b.cols do
      local sum = 0.0
      for k = 1, a.cols do sum = sum + ai[k] * b[k][j] end
      oi[j] = sum
    end
  end
  return out
end

function Matrix.__sub(a, b)
  local out = Matrix.new(a.rows, a.cols)
  for i = 1, a.rows do
    for j = 1, a.cols do out[i][j] = a[i][j] - b[i][j] end
  end
  return out
end

-- Lower triangular L with L * L^T = self (symmetric positive definite)
function Matrix:cholesky()
  local n = self.rows
  local l = Matrix.new(n, n)
  for i = 1, n do
    for j = 1, i do
      local sum = self[i][j]
      for k = 1, j - 1 do sum = sum - l[i][k] * l[j][k] end
      if i == j then
        assert(sum > 0, "matrix is not positive definite")
        l[i][i] = math.sqrt(sum)
      else
        l[i][j] = sum / l[j][j]
      end
    end
  end
  return l
end

-- Solves self * x = b for a column vector b
function Matrix:solve(b)
  local l, n = self:cholesky(), self.rows
  local y, x = {}, Matrix.new(n, 1)
  for i = 1, n do
    local sum = b[i][1]
    for k = 1, i - 1 do sum = sum - l[i][k] * y[k] end
    y[i] = sum / l[i][i]
  end
  for i = n, 1, -1 do
    local sum = y[i]
    for k = i + 1, n do sum = sum - l[k][i] * x[k][1] end
    x[i][1] = sum / l[i][i]
  end
  return x
end

local function fit(x, y)
  local xt = x:transpose()
  local beta = (xt * x):solve(xt * y)
  local residuals = y - x * beta
  local mean = 0
  for i = 1, y.rows do mean = mean + y[i][1] end
  mean = mean / y.rows
  local ssRes, ssTot = 0, 0
  for i = 1, y.rows do
    ssRes = ssRes + residuals[i][1] ^ 2
    ssTot = ssTot + (y[i][1] - mean) ^ 2
  end
  return { beta = beta, r2 = 1 - ssRes / ssTot, stderr = math.sqrt(ssRes / (y.rows - x.cols)) }
end

local seed = 1234
local function random()
  seed = seed * 16807 % 2147483647
  return seed / 2147483647
end

-- Observations of a known linear model plus noise
local function makeData(observations, coefficients, noise)
  local xs, ys = {}, {}
  for i = 1, observations do
    local row, target = { 1 }, coefficients[1]
    for j = 2, #coefficients do
      row[j] = random() * 10 - 5
      target = target + coefficients[j] * row[j]
    end
    xs[i], ys[i] = row, { target + (random() - 0.5) * noise }
  end
  return Matrix.fromRows(xs), Matrix.fromRows(ys)
end

local N = tonumber(arg and arg[1]) or 800
local truth = { 3, -1.5, 0.25, 2, 0, -0.75, 1.125, 4 }
local worst, r2, spread = 0, 0, 0
for run = 1, N do
  local x, y = makeData(150 + run % 50, truth, run % 7 + 1)
  local model = fit(x, y)
  for i, coefficient in ipairs(truth) do
    worst = math.max(worst, math.abs(model.beta[i][1] - coefficient))
  end
  r2 = r2 + model.r2
  spread = spread + model.stderr
end
print(string.format("leastsq fits=%d worst=%.6f r2=%.6f stderr=%.6f", N, worst, r2 / N, spread / N))
