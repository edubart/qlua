--@ numeric small=12
-- SciMark SOR: Jacobi successive over-relaxation on a 100 x 100 grid.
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

local function sor(mat, m, n, cycles, omega)
  local om4, om1 = omega*0.25, 1.0-omega
  m = m - 1
  n = n - 1
  for i=1,cycles do
    for y=2,m do
      local v, vp, vn = mat[y], mat[y-1], mat[y+1]
      for x=2,n do
        v[x] = om4*((vp[x]+vn[x])+(v[x-1]+v[x+1])) + om1*v[x]
      end
    end
  end
end

local N = tonumber(arg and arg[1]) or 3400
local n = 100
local mat = {}
for y = 1, n do
  local row = {}
  for x = 1, n do row[x] = rand() end
  mat[y] = row
end
sor(mat, n, n, N, 1.25)
local sum = 0
for y = 1, n do
  for x = 1, n do sum = sum + mat[y][x] * (x + 2*y) end
end
print(string.format("sor %.6f %.9f", sum, mat[50][50]))
