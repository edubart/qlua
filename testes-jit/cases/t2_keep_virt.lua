-- making a temporary table takes all registers, and tables that a loop keeps
-- live only there: a slot that was a copy of one is its own value from then on
-- (t2.virt.keptcopy; seen with LUA_JIT_VIRTUAL=1)
local M = {}
M.__eq = function (a, b) return a.v == b.v end
local function mk(v) return setmetatable({v = v}, M) end
local function f(t, n)
  local r = 0
  for i = 1, n do
    local j = 0
    repeat j = j + 1; r = r + (mk(i % 5) == t[1] and 1 or 2) until j > 3
  end
  return r
end
local t = {mk(3), mk(2)}
for i = 1, 5 do print(f(t, 60)) end
t[1] = setmetatable({z = 1, w = 2, v = 3}, M)
for i = 1, 5 do print(f(t, 60)) end
t[1] = setmetatable({v = 2.5}, M)
for i = 1, 5 do print(f(t, 60)) end
M.__eq = function (a, b) return b.v > a.v end
for i = 1, 5 do print(f(t, 60)) end
