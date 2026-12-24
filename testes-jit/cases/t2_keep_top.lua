-- getmetatable leaves three values above its argument, next two: no value that
-- a loop keeps lies there (only the self-check sees it: LUA_JIT_T2REGS=1)
local getmetatable, next = getmetatable, next
local M = {}
local function f(t, u, n)
  local r = 0
  for i = 1, n do
    r = r + t.x
    if getmetatable(u) then r = r + t.y end
    r = r + t.z
    if getmetatable(t) then r = r + t.w end
  end
  return r
end
local function g(t, u, n)  -- (the kept value is copied, with its type)
  local r, a = 0
  for i = 1, n do
    if getmetatable(u) then a = t.x end
    if next(u) then a = t.x end
    if a then r = r + 1 end
  end
  return r, a
end
local t, u = setmetatable({x = 1, y = 2, z = 3, w = 4}, M), setmetatable({1}, M)
for i = 1, 4 do print(f(t, u, 50), g(t, u, 50)) end
t.x = 1.5; t.z = 2.25
for i = 1, 4 do print(f(t, u, 50), g(t, u, 50)) end
t.x = "x"
for i = 1, 4 do print(g(t, u, 50)) end
