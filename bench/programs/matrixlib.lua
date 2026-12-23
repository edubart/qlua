--@ other small=1
-- A small matrix/vector class library with operator metamethods (__add,
-- __sub, __mul, __unm, __eq, __len, __index/__newindex for element access
-- through methods), used to solve linear systems by Gaussian elimination
-- with partial pivoting, invert matrices, and estimate dominant
-- eigenvalues by power iteration.

local N = tonumber(arg and arg[1]) or 22   -- number of rounds

local format, abs, sqrt = string.format, math.abs, math.sqrt

local seed = 16180339
local function rand()
  seed = (seed * 16807) % 2147483647
  return seed / 2147483647
end

---------------------------------------------------------------- Vector

local Vector = {}
Vector.__index = Vector

local function vec(n, fill)
  local v = { n = n }
  for i = 1, n do v[i] = fill or 0 end
  return setmetatable(v, Vector)
end

function Vector.from(t)
  local v = vec(#t)
  for i = 1, #t do v[i] = t[i] end
  return v
end

function Vector.__len(a) return a.n end

function Vector.__add(a, b)
  local r = vec(a.n)
  for i = 1, a.n do r[i] = a[i] + b[i] end
  return r
end

function Vector.__sub(a, b)
  local r = vec(a.n)
  for i = 1, a.n do r[i] = a[i] - b[i] end
  return r
end

function Vector.__unm(a)
  local r = vec(a.n)
  for i = 1, a.n do r[i] = -a[i] end
  return r
end

function Vector.__mul(a, b)
  -- scalar * vector, vector * scalar, or dot product
  if type(a) == "number" then
    local r = vec(b.n)
    for i = 1, b.n do r[i] = a * b[i] end
    return r
  elseif type(b) == "number" then
    return b * a
  end
  local s = 0
  for i = 1, a.n do s = s + a[i] * b[i] end
  return s
end

function Vector.__eq(a, b)
  if a.n ~= b.n then return false end
  for i = 1, a.n do
    if abs(a[i] - b[i]) > 1e-9 then return false end
  end
  return true
end

function Vector:norm() return sqrt(self * self) end

function Vector:normalized() return self * (1 / self:norm()) end

---------------------------------------------------------------- Matrix

-- elements stored row-major in a flat array; m:get(i, j), m:set(i, j, v)
local Matrix = {}
local MatrixMeta = {}

function MatrixMeta.__index(m, k)
  local method = Matrix[k]
  if method then return method end
  if type(k) == "number" then
    -- m[i] returns row i as a fresh Vector
    local r = vec(m.cols)
    for j = 1, m.cols do r[j] = m.data[(k - 1) * m.cols + j] end
    return r
  end
  return nil
end

function MatrixMeta.__newindex(m, k, v)
  if type(k) == "number" then
    for j = 1, m.cols do m.data[(k - 1) * m.cols + j] = v[j] end
  else
    rawset(m, k, v)
  end
end

local function mat(rows, cols, fill)
  local data = {}
  for i = 1, rows * cols do data[i] = fill or 0 end
  return setmetatable({ rows = rows, cols = cols, data = data }, MatrixMeta)
end

function Matrix.identity(n)
  local m = mat(n, n)
  for i = 1, n do m:set(i, i, 1) end
  return m
end

function Matrix:get(i, j) return self.data[(i - 1) * self.cols + j] end
function Matrix:set(i, j, v) self.data[(i - 1) * self.cols + j] = v end

function Matrix:copy()
  local m = mat(self.rows, self.cols)
  for i = 1, #self.data do m.data[i] = self.data[i] end
  return m
end

function Matrix:transpose()
  local t = mat(self.cols, self.rows)
  for i = 1, self.rows do
    for j = 1, self.cols do t:set(j, i, self:get(i, j)) end
  end
  return t
end

function MatrixMeta.__add(a, b)
  local r = mat(a.rows, a.cols)
  for i = 1, #a.data do r.data[i] = a.data[i] + b.data[i] end
  return r
end

function MatrixMeta.__sub(a, b)
  local r = mat(a.rows, a.cols)
  for i = 1, #a.data do r.data[i] = a.data[i] - b.data[i] end
  return r
end

function MatrixMeta.__mul(a, b)
  if type(a) == "number" then
    local r = mat(b.rows, b.cols)
    for i = 1, #b.data do r.data[i] = a * b.data[i] end
    return r
  end
  if getmetatable(b) == Vector then
    local r = vec(a.rows)
    for i = 1, a.rows do
      local s = 0
      for j = 1, a.cols do s = s + a:get(i, j) * b[j] end
      r[i] = s
    end
    return r
  end
  assert(a.cols == b.rows, "dimension mismatch")
  local r = mat(a.rows, b.cols)
  for i = 1, a.rows do
    for j = 1, b.cols do
      local s = 0
      for k = 1, a.cols do s = s + a:get(i, k) * b:get(k, j) end
      r:set(i, j, s)
    end
  end
  return r
end

function MatrixMeta.__eq(a, b)
  if a.rows ~= b.rows or a.cols ~= b.cols then return false end
  for i = 1, #a.data do
    if abs(a.data[i] - b.data[i]) > 1e-6 then return false end
  end
  return true
end

-- solve A x = b by Gaussian elimination with partial pivoting
function Matrix:solve(b)
  local n = self.rows
  local a = self:copy()
  local x = Vector.from(b)
  for col = 1, n do
    local pivot, best = col, abs(a:get(col, col))
    for r = col + 1, n do
      local v = abs(a:get(r, col))
      if v > best then pivot, best = r, v end
    end
    if best < 1e-12 then error("singular matrix") end
    if pivot ~= col then
      local tmp = a[col]
      a[col] = a[pivot]
      a[pivot] = tmp
      x[col], x[pivot] = x[pivot], x[col]
    end
    local d = a:get(col, col)
    for r = col + 1, n do
      local f = a:get(r, col) / d
      if f ~= 0 then
        for c = col, n do a:set(r, c, a:get(r, c) - f * a:get(col, c)) end
        x[r] = x[r] - f * x[col]
      end
    end
  end
  for r = n, 1, -1 do
    local s = x[r]
    for c = r + 1, n do s = s - a:get(r, c) * x[c] end
    x[r] = s / a:get(r, r)
  end
  return x
end

function Matrix:inverse()
  local n = self.rows
  local inv = mat(n, n)
  for j = 1, n do
    local e = vec(n)
    e[j] = 1
    local col = self:solve(e)
    for i = 1, n do inv:set(i, j, col[i]) end
  end
  return inv
end

function Matrix:power_iteration(iters)
  local v = vec(self.rows, 1):normalized()
  local lambda = 0
  for _ = 1, iters do
    local w = self * v
    lambda = v * w
    v = w:normalized()
  end
  return lambda, v
end

---------------------------------------------------------------- main

-- known answer: a 3x3 system
do
  local a = mat(3, 3)
  local vals = { 2, 1, -1, -3, -1, 2, -2, 1, 2 }
  for i = 1, 9 do a.data[i] = vals[i] end
  local x = a:solve({ 8, -11, -3 })
  assert(x == Vector.from({ 2, 3, -1 }), "solve self-test")
  assert(a * a:inverse() == Matrix.identity(3), "inverse self-test")
end

local function random_matrix(n)
  local m = mat(n, n)
  for i = 1, n do
    for j = 1, n do m:set(i, j, rand() * 2 - 1) end
    m:set(i, i, m:get(i, i) + n)   -- diagonally dominant, well conditioned
  end
  return m
end

local residual_max, trace_sum, lambda_sum, checksum = 0, 0, 0, 0
for round = 1, N do
  local n = 24 + round % 8
  local a = random_matrix(n)
  -- solve several right-hand sides and check the residual
  for k = 1, 4 do
    local b = vec(n)
    for i = 1, n do b[i] = rand() * 10 end
    local x = a:solve(b)
    local r = (a * x - b):norm()
    if r > residual_max then residual_max = r end
    checksum = checksum + x[1] + x[n]
  end
  -- inverse: A * A^-1 must be the identity
  local inv = a:inverse()
  assert(a * inv == Matrix.identity(n), "inverse check failed")
  -- symmetric matrix with a dominant eigenvalue for power iteration
  local s = a + a:transpose() + n * mat(n, n, 1)
  local lambda, v = s:power_iteration(60)
  assert((s * v - lambda * v):norm() < 1e-3 * abs(lambda), "power iteration did not converge")
  lambda_sum = lambda_sum + lambda
  for i = 1, n do trace_sum = trace_sum + inv:get(i, i) end
end

assert(residual_max < 1e-9, "residual too large")
print(format("matrixlib rounds=%d lambda=%.6f trace=%.6f checksum=%.6f",
  N, lambda_sum, trace_sum, checksum))
