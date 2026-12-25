-- a method that is changed in classes of two layouts, by one store of a
-- region: what others remember of it is no longer true
local function class (n)
  local c = {}
  for i = 1, n do c["c" .. n .. i] = i end
  c.__index = c
  c.area = function (o) return o.x end
  return c
end
local fs = {function (o) return o.x + 1 end, function (o) return o.x * 100 end}
local cls, objs = {}, {}
for k = 1, 12 do
  cls[k] = class(k % 2 * 14 + 4); objs[k] = setmetatable({x = k}, cls[k])
end
local function run (n)
  local s = 0
  for i = 1, n do
    local k = i % 12 + 1
    local c, o = cls[k], objs[k]
    s = s + o:area()
    c.area = fs[i // 12 % 2 + 1]
    s = s + o:area() * 3
  end
  return s
end
for r = 1, 8 do print(run(120 + r)) end
