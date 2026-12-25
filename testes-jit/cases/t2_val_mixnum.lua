-- A variable that is an integer on one way and a float on the other: a float in the
-- compiled loop, and whether it stands for an integer.
local huge, big = math.huge, 1 << 53
local function score (n)          -- grows by integers or by halves
  local s, w = 0, 0
  for i = 1, n do
    if i % 3 == 0 then s = s + 0.5 elseif i % 3 == 1 then s = s + 1 else s = s - 2 end
    if s > 50 then s = 0 end
    w = w + s
  end
  return s, w
end
local function weight (n, u)      -- an integer 0 that floats may replace
  local s, t = 0.0, 0.0
  for i = 1, n do
    local w = 0
    if i & 1 == 0 then w = u * 0.5 end
    s = s + w; t = t + w * u; u = 1.0 + (w - t) * 1e-3
  end
  return s, t, u
end
local function clamp (t)          -- enters as a float, goes on as either
  local v, n = t[1], 0
  for i = 1, #t do
    v = v + t[i]
    if v < 0 then v = 0 elseif v > 9 then v = 9 end
    if v == 0 then n = n + 1 end
  end
  return v, n
end
local function count (n, d)       -- up to where a float is no longer exact
  local s, k = 0, 0
  for i = 1, n do
    if i == 7 then s = s + 0.0 elseif i == 9 then s = 1 end
    s = s + d
    if i > 60 then k = k + 1 end
  end
  return s, k
end
local function var (n, x)         -- an integer that is no constant
  local s = 0.5
  for i = 1, n do
    if i % 4 == 0 then s = x + i elseif i % 4 == 1 then s = s * 0.5 end
  end
  return s
end
local function ops (n, x)
  local a, b, c, d, e, f = 0, 0, 0, 0, 0, 0
  for i = 1, n do
    local v = 3
    if i % x == 0 then v = 2.5 end
    a = a + v * 2; b = b + v / 2; c = c - v; d = d + v * v
    if v < i then e = e + 1 end
    if v <= 2 then f = f + 1 elseif v == 3 then f = f - 1 end
  end
  return a, b, c, d, e, f
end
local function zero (n)           -- the signs of zeros
  local r = 0
  for i = 1, n do
    local z = 0
    if i % 2 == 0 then z = -0.0 end
    local y = z + 0
    local w = z * 3
    r = r + (1 / y > 0 and 1 or 2) + (1 / w > 0 and 10 or 20) + (1 / z > 0 and 100 or 200)
  end
  return r
end
local function store (t, n)       -- an integer among floats
  for i = 1, n do
    local v = 0
    if t[i] > 1 then v = t[i] * 0.5 end
    t[i] = v
  end
  return t[1], t[n]
end
local function lib (n)
  local s = 0
  for i = 1, n do
    local v = 4
    if i % 2 == 0 then v = 2.25 end
    s = s + math.sqrt(v) + math.floor(v)
  end
  return s
end
local function inner (t, n)       -- of loops in loops
  local tot = 0
  for r = 1, n do
    local s = 0
    for i = 1, #t do
      local m = 0
      for j = 1, i % 4 do m = m + t[j] end
      s = s + m * 0.125
      if s > 9 then s = 0 end
    end
    tot = tot + s
  end
  return tot
end
local function outer (t)          -- read after the loop
  local i, v = 0, 1.5
  while true do
    i = i + 1
    local x = t[i]
    if x == nil then break end
    if x > 2 then v = 1 else v = v + x end
  end
  return v
end
local F, G = {}, {}
for i = 1, 40 do F[i] = (i % 7 - 3) * 0.75 end
for k = 1, 30 do
  print(score(20 + k)); print(weight(30 + k, 1.0)); print(clamp(F))
  print(count(k, 1), count(k, 0.5)); print(var(k, 5)); print(ops(40, k % 5 + 1)); print(zero(k))
  for i = 1, 40 do G[i] = k > 20 and F[i] or i + 1.5 end
  print(store(G, 40)); print(lib(k)); print(inner(F, k)); print(outer(F))
end
print(count(80, big // 40)); print(count(80, -(big // 40))); print(count(80, big // 40 + 1))
print(var(80, big)); print(var(80, big + 1)); print(var(80, -big - 5)); print(var(83, math.maxinteger - 100))
F[20] = huge; print(clamp(F)); F[20] = 0 / 0; print((clamp(F)))
F[20] = 3; print(clamp(F), inner(F, 5), outer(F))
