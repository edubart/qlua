-- two number types known for a field by its name, and an example that lacks it, before a
-- check there ever failed: the compiler crashed
local function show (v, d, seen)
  if type(v) == "table" then
    local s = {}
    return "{" .. table.concat(s, " ") .. "}"
  end
end
local function out (...) local t, seen = table.pack(...), {n = 0}
  for i = 1, t.n do t[i] = show(t[i], 0, seen) end
  print(table.concat(t, " ")) end
local function obj (i) return {x = i * 1.5, y = i, z = i} end
local function class (k)
  local C = {y = 0.25 * k, z = k}
  C.__lt = function (a, b) return a.x < b.x end
  return C
end
local C1, C2, C3 = class(1), class(2), class(3)
function f1 (P, G, n)
for i = 1, n do
if a1 == a1 then
end
end
return s, a1, a2, a3.x, a4.x end
function f2 (P, G, n)
for i = n, 1, -1 do
end
return s, a1, a2.z, a3 end
function f3 (P, G, n)
local s = 0
local a1 = setmetatable({x = 0, y = 0}, C1)
local a2 = setmetatable(a1, C1)
for i = 2, n, 2 do
if a2 < a2 then s = s + 1 end
a1 = setmetatable({x = (a2.y + 0.5) + a1.x, y = i}, C1)
a2 = setmetatable({x = (a1.y + i) + s, y = P.x}, C1)
end
return s, a1, a2.x end
do local P, G = obj(3), {} P[1] = 2; P[2] = 0.5; for turn = 1, 9 do
out(pcall(f2, P, G, turn * 7)); out(P, G[1], G[3]) end end
do local P, G = obj(3), {} P[1] = 2; P[2] = 0.5; for turn = 1, 9 do
out(pcall(f3, P, G, turn * 7)); out(P, G[1], G[3]) end end