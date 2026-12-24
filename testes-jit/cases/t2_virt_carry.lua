-- items carried from turn to turn ('carry'), with tables that are not created
-- in the same loop, and some that are made late or whose metatable is set
local V = {}; V.__index = V
V.__add = function(a, b) return setmetatable({x = a.x + b.x}, V) end
local function vec(x) return setmetatable({x = x}, V) end
local keep
local function f(n, mode)
  local t, u = {1.5}, {2}
  for i = 2, n do
    local l = {i, 2}
    local v = vec(i) + vec(l[1])
    if mode == 1 and i % 40 == 0 then keep = v end
    if mode == 2 and i % 60 == 0 then keep = l; l[2] = 3 end
    if mode == 3 then v = setmetatable(l, V) end
    t[i] = t[i - 1] * 0.5 + (v.x or 1) + l[2]
    if mode == 4 and i % 30 == 0 then t[i] = i end
  end
  for i = 2, n do u[i] = u[i - 1] + vec(i).x; if mode == 1 and i == n - 1 then u[i] = 0 end end
  return t[n], u[n], keep and (keep.x or keep[2])
end
for r = 1, 4 do for mode = 0, 4 do print(mode, f(200, mode)) end end
-- the table itself is new in every turn, or a constructor's
local function g(n)
  local s = 0
  for i = 1, n do
    local t = {i, 0, 0, 0}
    for j = 2, 4 do t[j] = t[j - 1] + 1 end
    s = s + t[4]
  end
  return s
end
print(g(300), g(300))
-- 'pairs' over a table that would not be needed, and new ones in the loop
local function h(n)
  local s = 0
  for i = 1, n do
    for k, v in pairs({x = i, y = 2}) do local p = vec(v); s = s + p.x + #k end
  end
  return s
end
print(h(100), h(100))
