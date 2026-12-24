--@ numeric small=5
-- SciMark FFT: complex transforms of 1024 points, forwards and back.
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

local pi, sin = math.pi, math.sin

local function bitreverse(v, n)
  local j = 0
  for i=0,2*n-4,2 do
    if i < j then
      v[i+1], v[i+2], v[j+1], v[j+2] = v[j+1], v[j+2], v[i+1], v[i+2]
    end
    local k = n
    while k <= j do j = j - k; k = k / 2 end
    j = j + k
  end
end

local function transform(v, n, dir)
  if n <= 1 then return end
  bitreverse(v, n)
  local dual = 1
  repeat
    local dual2 = 2*dual
    for i=1,2*n-1,2*dual2 do
      local j = i+dual2
      local ir, ii = v[i], v[i+1]
      local jr, ji = v[j], v[j+1]
      v[j], v[j+1] = ir - jr, ii - ji
      v[i], v[i+1] = ir + jr, ii + ji
    end
    local theta = dir * pi / dual
    local s, s2 = sin(theta), 2.0 * sin(theta * 0.5)^2
    local wr, wi = 1.0, 0.0
    for a=3,dual2-1,2 do
      wr, wi = wr - s*wi - s2*wr, wi + s*wr - s2*wi
      for i=a,a+2*(n-dual2),2*dual2 do
        local j = i+dual2
        local jr, ji = v[j], v[j+1]
        local dr, di = wr*jr - wi*ji, wr*ji + wi*jr
        local ir, ii = v[i], v[i+1]
        v[j], v[j+1] = ir - dr, ii - di
        v[i], v[i+1] = ir + dr, ii + di
      end
    end
    dual = dual2
  until dual >= n
end

local N = tonumber(arg and arg[1]) or 1400
local n = 1024
local v, orig = {}, {}
for i = 1, 2*n do v[i] = rand(); orig[i] = v[i] end
local spectrum = 0
for cycle = 1, N do
  transform(v, n, -1)
  spectrum = spectrum + v[cycle % (2*n) + 1]
  transform(v, n, 1)
  local norm = 1.0 / n
  for i = 1, 2*n do v[i] = v[i] * norm end
end
for i = 1, 2*n do
  if math.abs(v[i] - orig[i]) > 1e-9 then error("the inverse is wrong") end
end
print(string.format("fft %.6f %.9f", spectrum, v[1]))
