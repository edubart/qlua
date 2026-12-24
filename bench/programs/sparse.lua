--@ numeric small=50
-- SciMark SPARSE: a sparse matrix of 1000 rows and 5000 values times a vector.
-- From Lua SciMark (2010-12-20), a literal translation of SciMark 2.0a by
-- Roldan Pozo and Bruce Miller (math.nist.gov/scimark2).  Copyright (C)
-- 2006-2010 Mike Pall, MIT licence: LICENSES.md.  Changed: plain tables on every
-- engine (the original takes FFI arrays on LuaJIT), a checksum, no timing.

-- Lagged Fibonacci generator with j, k, M = 5, 17, 31, as in SciMark.
local rand
do
  local m, j, seed = {}, 1, 101009
  for i = 17, 1, -1 do
    seed = (seed*9069) % (2^31)
    m[i] = seed
  end
  function rand()
    local h = j - 5
    if h < 1 then h = h + 17 end
    local k = m[h] - m[j]
    if k < 0 then k = k + 2147483647 end
    m[j] = k
    if j < 17 then j = j + 1 else j = 1 end
    return k * (1.0/2147483647.0)
  end
end

local function random_vector(n)
  local v = {}
  for x = 1, n do v[x] = rand() end
  return v
end

local floor = math.floor

local function multiply(n, cycles, vy, val, row, col, vx)
  for p=1,cycles do
    for r=1,n do
      local sum = 0
      for i=row[r],row[r+1]-1 do sum = sum + vx[col[i]] * val[i] end
      vy[r] = sum
    end
    vx[p % n + 1] = vy[(7*p) % n + 1]   -- (another vector each time)
  end
end

local N = tonumber(arg and arg[1]) or 11000
local n, nz = 1000, 5000
local nr = floor(nz/n)
local vx, val = random_vector(n), random_vector(nr*n)
local vy, col, row = {}, {}, { 1 }
for r=1,n do
  local step = floor(r/nr)
  if step < 1 then step = 1 end
  local rr = row[r]
  row[r+1] = rr+nr
  for i=0,nr-1 do col[rr+i] = 1+i*step end
end
multiply(n, N, vy, val, row, col, vx)
local sum = 0
for r = 1, n do sum = sum + r * vy[r] end
print(string.format("sparse %.6e", sum))
