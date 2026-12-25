--@ numeric small=28
-- Cyclic Jacobi eigenvalue method on dense symmetric matrices: rotate away the
-- off-diagonal entries until they vanish, keeping the eigenvectors. Checked by
-- the trace, the Frobenius norm and the residual |A v - lambda v|.
local n = tonumber(arg and arg[1]) or 130

local sqrt, abs, floor = math.sqrt, math.abs, math.floor

local function newMatrix(size, fill)
  local m = {}
  for i = 1, size do
    local row = {}
    for j = 1, size do row[j] = fill end
    m[i] = row
  end
  return m
end

local function symmetric(size, seed)
  local m = newMatrix(size, 0.0)
  local s = seed
  for i = 1, size do
    for j = i, size do
      s = s * 16807 % 2147483647
      local v = s / 2147483647 - 0.5
      m[i][j], m[j][i] = v, v
    end
    m[i][i] = m[i][i] + i / size * 4
  end
  return m
end

local function copy(m)
  local c = {}
  for i = 1, #m do
    local row, src = {}, m[i]
    for j = 1, #src do row[j] = src[j] end
    c[i] = row
  end
  return c
end

local function offNorm(a)
  local sum = 0.0
  for i = 1, #a - 1 do
    local row = a[i]
    for j = i + 1, #a do sum = sum + row[j] * row[j] end
  end
  return sqrt(2 * sum)
end

local function rotate(a, v, p, q)
  local apq = a[p][q]
  local theta = (a[q][q] - a[p][p]) / (2 * apq)
  local t = 1 / (abs(theta) + sqrt(theta * theta + 1))
  if theta < 0 then t = -t end
  local c = 1 / sqrt(t * t + 1)
  local s = t * c
  local size = #a
  for k = 1, size do
    local row = a[k]
    local akp, akq = row[p], row[q]
    row[p] = c * akp - s * akq
    row[q] = s * akp + c * akq
  end
  local rp, rq = a[p], a[q]
  for k = 1, size do
    local apk, aqk = rp[k], rq[k]
    rp[k] = c * apk - s * aqk
    rq[k] = s * apk + c * aqk
  end
  for k = 1, size do
    local row = v[k]
    local x, y = row[p], row[q]
    row[p] = c * x - s * y
    row[q] = s * x + c * y
  end
end

local function jacobi(matrix)
  local a = copy(matrix)
  local size = #a
  local v = newMatrix(size, 0.0)
  for i = 1, size do v[i][i] = 1.0 end
  local sweeps, rotations = 0, 0
  while offNorm(a) > 1e-9 do
    sweeps = sweeps + 1
    if sweeps > 40 then error("no convergence") end
    for p = 1, size - 1 do
      for q = p + 1, size do
        if abs(a[p][q]) > 1e-12 then
          rotate(a, v, p, q)
          rotations = rotations + 1
        end
      end
    end
  end
  local values = {}
  for i = 1, size do values[i] = a[i][i] end
  return values, v, sweeps, rotations
end

local function residual(a, values, v)
  local worst = 0.0
  local size = #a
  for j = 1, size do
    for i = 1, size do
      local row, sum = a[i], 0.0
      for k = 1, size do sum = sum + row[k] * v[k][j] end
      local r = abs(sum - values[j] * v[i][j])
      if r > worst then worst = r end
    end
  end
  return worst
end

local a = symmetric(n, 2024)
local values, vectors, sweeps, rotations = jacobi(a)

local trace, frob, sumValues, sumSquares = 0, 0, 0, 0
for i = 1, n do
  trace = trace + a[i][i]
  sumValues = sumValues + values[i]
  sumSquares = sumSquares + values[i] * values[i]
  for j = 1, n do frob = frob + a[i][j] * a[i][j] end
end
if abs(trace - sumValues) > 1e-7 then error("trace mismatch") end
if abs(frob - sumSquares) > 1e-7 * frob then error("norm mismatch") end
if residual(a, values, vectors) > 1e-7 then error("bad eigenvectors") end

table.sort(values)
print(string.format("size %d sweeps %d rotations %d", n, sweeps, rotations))
print(string.format("min %.6f median %.6f max %.6f", values[1], values[floor((n + 1) / 2)], values[n]))
print(string.format("trace %.6f frobenius %.6f", sumValues, sqrt(sumSquares)))
