-- tier 2: more methods at one call than are remembered (MAXFNS), in guesses
-- that depend on others ('addfn' wrote past its array)
local function class(m) local c = {m1 = m}; c.__index = c; return c end
local C = {class(function(s, a) return a + 1 end), class(function(s, a) return s.x + a end),
  class(function(s, a) return a * 2 end), class(function(s, a) return s.x * a end),
  class(function(s, a) return a - 1 end), class(function(s, a) return a // 2 end),
  class(function(s, a) return -a end), class(function(s, a) return a - s.x end)}
local O = {}
for i = 1, 8 do O[i] = setmetatable({x = i}, C[i]) end
local function many(n)
  local s = 0
  for i = 1, n do
    local o = O[i % (i < 40 and 1 or i < 80 and 2 or i < 120 and 3 or i < 160 and 4 or i < 200 and 5 or 8) + 1]
    s = s + o:m1(o:m1(2))
    s = s + o:m1(i) * 2 + o:m1(s)
    s = s + o:m1(s) + math.max(o:m1(1), o:m1(s))
    s = s % 99991
  end
  return s
end
for r = 1, 20 do print(many(100 * r)) end

-- one of the functions is known when the region is planned, but no longer when it is
-- written (from fuzz.sh --gen t2, seed 311; the self-check sees it in half of the runs)
local AV = {}
for i = -2, 12 do AV[i] = i end
local L1 = function(x) local z1 = x; local z2 = z1 - U2; return ((TA[1] - x) / (U2 + z2)) end
local L3 = function(...) local x, y, z = ...; return z end
local L4 = function(v, x) return x end
local K1 = function(x, y) return x * 0.5 + y end
local LALT = {L1, nil, L3, L4, K1, K1, L4, math.abs, K1}
local function F2(a, b, c, t, N)
  local p, n = 1e308, 0
  for i = -2, N, 1 do
    b = L3(-3, i, b); 
    L3(AV[i], AV[i]); 
    p = t[1]; 
    GV = p; 
    t[2] = (100 * p); 
  end
  return b, p
end
for it = 1, 40 do
  local h = (it * 7 + 65) % 23
  if it % 7 == 0 then U2 = (it % 2 == 0) and 0.5 or 3 end
  if it % 14 == 3 then L3 = LALT[(h + 3) % #LALT + 1] end
  if it % 10 == 3 then TA = {1, 2.5, 3, 4} end
  local tk = (it < 20) and 2 or (h % 8 + 1)
  local t = tk == 1 and {1, 2, 3, 4, 5, 6, 7, 8} or {}
  print("planned", it, (pcall(F2, a, b, c, t, (it % 9) + 1)))
end
