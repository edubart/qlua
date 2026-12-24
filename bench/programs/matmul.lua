--@ numeric small=40
-- Dense floating-point matrix multiplication with matrices stored as tables
-- of row tables. Multiplies A*B with the textbook triple loop, then again
-- as A*(B^T)^T using a transpose and row-by-row dot products, checks the
-- two agree, and repeats with a chain of products.

local N = tonumber(arg and arg[1]) or 260

local function new_matrix(rows, cols, fill)
  local m = {}
  for i = 1, rows do
    local row = {}
    for j = 1, cols do
      row[j] = fill(i, j)
    end
    m[i] = row
  end
  return m
end

local function transpose(a)
  local rows, cols = #a, #a[1]
  local t = {}
  for j = 1, cols do
    local row = {}
    for i = 1, rows do
      row[i] = a[i][j]
    end
    t[j] = row
  end
  return t
end

-- Textbook i-j-k product.
local function multiply(a, b)
  local n, m, p = #a, #b, #b[1]
  local c = {}
  for i = 1, n do
    local ai = a[i]
    local ci = {}
    for j = 1, p do
      local sum = 0.0
      for k = 1, m do
        sum = sum + ai[k] * b[k][j]
      end
      ci[j] = sum
    end
    c[i] = ci
  end
  return c
end

-- Product with B already transposed: every inner loop walks two rows.
local function multiply_transposed(a, bt)
  local n, p, m = #a, #bt, #a[1]
  local c = {}
  for i = 1, n do
    local ai = a[i]
    local ci = {}
    for j = 1, p do
      local bj = bt[j]
      local sum = 0.0
      for k = 1, m do
        sum = sum + ai[k] * bj[k]
      end
      ci[j] = sum
    end
    c[i] = ci
  end
  return c
end

local function trace(m)
  local s = 0.0
  for i = 1, #m do
    s = s + m[i][i]
  end
  return s
end

local function max_abs_diff(a, b)
  local d = 0.0
  for i = 1, #a do
    local ai, bi = a[i], b[i]
    for j = 1, #ai do
      local x = math.abs(ai[j] - bi[j])
      if x > d then d = x end
    end
  end
  return d
end

-- Known answer on a small case.
do
  local a = { { 1, 2 }, { 3, 4 } }
  local b = { { 5, 6 }, { 7, 8 } }
  local c = multiply(a, b)
  if c[1][1] ~= 19 or c[1][2] ~= 22 or c[2][1] ~= 43 or c[2][2] ~= 50 then
    error("2x2 product wrong")
  end
end

local n = N
local a = new_matrix(n, n, function(i, j) return ((i * 7 + j * 3) % 17 - 8) / 9 end)
local b = new_matrix(n, n, function(i, j) return ((i * 5 + j * 11) % 13 - 6) / 7 end)

local c1 = multiply(a, b)
local c2 = multiply_transposed(a, transpose(b))
if max_abs_diff(c1, c2) > 1e-9 then
  error("products disagree")
end

-- A short chain: C <- (C * A) scaled back to keep values bounded.
local c = c1
for step = 1, 3 do
  c = multiply_transposed(c, transpose(a))
  local scale = 1.0 / (math.abs(trace(c)) + 1.0)
  for i = 1, n do
    local ci = c[i]
    for j = 1, n do
      ci[j] = ci[j] * scale
    end
  end
end

-- Transposing twice is the identity.
local tt = transpose(transpose(c))
if max_abs_diff(tt, c) ~= 0 then error("transpose") end

print(string.format("matmul n=%d trace1=%.6f trace=%.6f corner=%.6f",
  n, trace(c1), trace(c), c[n][1]))
