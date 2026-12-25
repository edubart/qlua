--@ numeric small=30
-- Linear programming with the two-phase simplex method on a dense tableau.
-- Production plans: maximise profit under resource limits and minimum orders.
-- Every optimum is proved by checking primal and dual solutions against the data.

local size = tonumber(arg and arg[1]) or 100
local EPS = 1e-9

local state = 31415
local function random(low, high)
  state = state * 16807 % 2147483647
  return low + state % (high - low + 1)
end

local function pivot(tab, basis, row, col)
  local pr = tab[row]
  local inverse = 1 / pr[col]
  for j = 1, #pr do pr[j] = pr[j] * inverse end
  pr[col] = 1
  for i = 1, #tab do
    local r = tab[i]
    local factor = r[col]
    if i ~= row and factor ~= 0 then
      for j = 1, #r do r[j] = r[j] - factor * pr[j] end
      r[col] = 0
    end
  end
  basis[row] = col
end

-- Minimises the last row of the tableau over the columns 1..columns.
local function optimise(tab, basis, columns)
  local m = #tab - 1
  local cost, pivots = tab[m + 1], 0
  while true do
    -- steepest column first; after many pivots Bland's rule, which cannot cycle
    local col, lowest = nil, -EPS
    for j = 1, columns do
      if cost[j] < lowest then
        col, lowest = j, cost[j]
        if pivots > 50 * m then break end
      end
    end
    if not col then return pivots end
    local row, least
    for i = 1, m do
      local r = tab[i]
      if r[col] > EPS then
        local ratio = r[#r] / r[col]
        if not row or ratio < least - EPS or (ratio < least + EPS and basis[i] < basis[row]) then
          row, least = i, ratio
        end
      end
    end
    if not row then error("unbounded") end
    pivot(tab, basis, row, col)
    pivots = pivots + 1
  end
end

-- max c.x with A x <= b and x >= 0; b may be negative. Returns x, duals y, pivots.
local function solve(A, b, c)
  local m, n = #A, #c
  local artificial = 0
  for i = 1, m do if b[i] < 0 then artificial = artificial + 1 end end
  local columns = n + m + artificial
  local tab, basis, phase1 = {}, {}, {}
  for j = 1, columns + 1 do phase1[j] = 0 end
  local extra = n + m
  for i = 1, m do
    local sign = b[i] < 0 and -1 or 1
    local row = {}
    for j = 1, n do row[j] = sign * A[i][j] end
    for j = n + 1, columns do row[j] = 0 end
    row[n + i] = sign
    row[columns + 1] = sign * b[i]
    basis[i] = n + i
    if sign < 0 then
      extra = extra + 1
      row[extra] = 1
      basis[i] = extra
      for j = 1, columns + 1 do
        if j <= n + m or j > columns then phase1[j] = phase1[j] - row[j] end
      end
    end
    tab[i] = row
  end

  local pivots = 0
  if artificial > 0 then
    tab[m + 1] = phase1
    pivots = optimise(tab, basis, n + m)
    if phase1[columns + 1] < -1e-6 then return nil end
    for i = 1, m do
      if basis[i] > n + m then
        for j = 1, n + m do
          if math.abs(tab[i][j]) > 1e-7 then pivot(tab, basis, i, j) break end
        end
      end
    end
  end

  local cost = {}
  for j = 1, columns + 1 do cost[j] = j <= n and -c[j] or 0 end
  for i = 1, m do
    local factor = cost[basis[i]]
    if factor ~= 0 then
      for j = 1, columns + 1 do cost[j] = cost[j] - factor * tab[i][j] end
    end
  end
  tab[m + 1] = cost
  pivots = pivots + optimise(tab, basis, n + m)

  local x, y = {}, {}
  for j = 1, n do x[j] = 0 end
  for i = 1, m do
    if basis[i] <= n then x[basis[i]] = tab[i][columns + 1] end
    y[i] = cost[n + i]
  end
  return x, y, pivots
end

local function dot(a, b)
  local sum = 0
  for i = 1, #a do sum = sum + a[i] * b[i] end
  return sum
end

local function verify(A, b, c, x, y)
  for i = 1, #b do
    if dot(A[i], x) > b[i] + 1e-6 or y[i] < -1e-6 then error("infeasible solution") end
  end
  for j = 1, #c do
    local price = 0
    for i = 1, #b do price = price + A[i][j] * y[i] end
    if price < c[j] - 1e-6 or x[j] < -1e-6 then error("not optimal") end
  end
  if math.abs(dot(c, x) - dot(b, y)) > 1e-5 then error("duality gap") end
end

local pivots, sum = 0, 0
for problem = 1, 4 do
  local products, resources, orders = size, math.floor(size * 0.75), math.floor(size / 4)
  local A, b, c = {}, {}, {}
  for j = 1, products do c[j] = random(20, 99) end
  for i = 1, resources do
    A[i] = {}
    for j = 1, products do A[i][j] = random(1, 3) == 1 and 0 or random(1, 50) end
    b[i] = random(2000, 6000) * 10
  end
  for i = resources + 1, resources + orders do   -- "at least" constraints, negated
    A[i] = {}
    for j = 1, products do A[i][j] = random(1, 4) == 1 and -random(1, 5) or 0 end
    A[i][random(1, products)] = -1
    b[i] = -random(5, 40)
  end
  local x, y, count = solve(A, b, c)
  if not x then error("no solution") end
  verify(A, b, c, x, y)
  local profit, made = dot(c, x), 0
  for j = 1, products do if x[j] > 1e-7 then made = made + 1 end end
  pivots, sum = pivots + count, sum + profit
  print(string.format("problem %d: profit %.4f with %d of %d products", problem, profit, made, products))
end
print(string.format("total %.4f after %d pivots", sum, pivots))
