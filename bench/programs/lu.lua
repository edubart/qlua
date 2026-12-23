--@ numeric small=1
-- SciMark LU: factorization of a dense 100 x 100 matrix with partial pivoting.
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

local abs = math.abs

local function factor(a, pivot, m, n)
  local min_m_n = m < n and m or n
  for j=1,min_m_n do
    local jp, t = j, abs(a[j][j])
    for i=j+1,m do
      local ab = abs(a[i][j])
      if ab > t then
        jp = i
        t = ab
      end
    end
    pivot[j] = jp
    if a[jp][j] == 0 then error("zero pivot") end
    if jp ~= j then a[j], a[jp] = a[jp], a[j] end
    if j < m then
      local recp = 1.0 / a[j][j]
      for k=j+1,m do
        local v = a[k]
        v[j] = v[j] * recp
      end
    end
    if j < min_m_n then
      for i=j+1,m do
        local vi, vj = a[i], a[j]
        local eij = vi[j]
        for k=j+1,n do vi[k] = vi[k] - eij * vj[k] end
      end
    end
  end
end

local function copy(dst, src, m, n)
  for y=1,m do
    local vd, vs = dst[y], src[y]
    for x=1,n do vd[x] = vs[x] end
  end
end

local N = tonumber(arg and arg[1]) or 200
local n = 100
local mat, tmp, pivot = {}, {}, {}
for y = 1, n do
  mat[y], tmp[y] = {}, {}
  for x = 1, n do mat[y][x] = rand() end
end
local sum = 0
for cycle = 1, N do
  mat[cycle % n + 1][1] = rand()   -- (another matrix each time)
  copy(tmp, mat, n, n)
  factor(tmp, pivot, n, n)
  for i = 1, n do sum = sum + abs(tmp[i][i]) + pivot[i] end
end
print(string.format("lu %.6f", sum))
