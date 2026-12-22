-- regions: 'UP.x' and 'UQ.x = v' where the upvalue of the running closure
-- is a local of the same frame (debug.upvaluejoin) that the region keeps
-- in a register: the table is the local's present value, not the one its
-- stack slot had.
local dbg = debug
local UP = {x = 1000}
local f
f = function (arr, n, join)
  local t = arr[1]
  local function cap() return t end
  if join then
    for k = 1, 10 do if dbg.getupvalue(f, k) == "UP" then dbg.upvaluejoin(f, k, cap, 1) end end
  end
  local s = 0
  for i = 1, n do
    t = arr[i]
    s = s + t.y + UP.x
  end
  return s
end
local arr = {}
for i = 1, 100 do arr[i] = {x = i, y = i * 0.5} end
for r = 1, 6 do print(r, f(arr, 100, r >= 4)) end
-- store

local UQ = {x = 0}
local g
g = function (arr, n, join)
  local t = arr[1]
  local function cap() return t end
  if join then
    for k = 1, 10 do if dbg.getupvalue(g, k) == "UQ" then dbg.upvaluejoin(g, k, cap, 1) end end
  end
  local s = 0.0
  for i = 1, n do
    t = arr[i]
    s = s + t.y
    UQ.x = i * 3
  end
  return s
end
for r = 1, 6 do
  print(r, g(arr, 100, r >= 4))
  local q = {} for i = 1, 100 do q[i] = arr[i].x end
  print(table.concat(q, " "))
end
