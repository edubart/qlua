local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
-- fields by '__index' in regions of the value compiler (ljit_v_table.c: 'vinherit')
local Base = {kind = "base", w = 2, n = 0}; Base.__index = Base
local Class = setmetatable({h = 3, name = "class"}, Base); Class.__index = Class
local function object (i) return setmetatable({x = i, y = 2 * i}, Class) end
local list = {}
for i = 1, 40 do list[i] = object(i) end
local function area (l, n)
  local s, k = 0, 0
  for i = 1, n do
    local o = l[i]
    s = s + o.w * o.h + o.x
    if o.kind == "base" then k = k + 1 end
    if o.missing then s = s + 1000 end
  end
  return s, k
end
local function one (o, n)
  local s = 0
  for i = 1, n do s = s + o.w * o.h; o.x = o.x + o.w; if i == 9 then o.n = i end; s = s + o.n end
  return s, o.x, rawget(o, "n")
end
for turn = 1, 5 do
  print(area(list, 40)); print(one(object(turn), 20))
  if turn == 2 then list[17].w = 0.5; list[18].missing = false
  elseif turn == 3 then Class.w = 10; Base.missing = 1
  elseif turn == 4 then setmetatable(Class, nil) print(pcall(area, list, 40)); setmetatable(Class, Base)
    setmetatable(list[3], {__index = function (_, k) return k == "kind" and "f" or 1 end}) end
end
-- changes inside of the loop
case("changed", function (it)
  local o, s = object(1), 0
  for i = 1, 30 do
    s = s + o.w
    if i == 10 then Class.w = 3 elseif i == 15 then Class.w = nil elseif i == 20 then Base.w = "7" elseif i == 25 then Base.w = 2 end
  end
  Class.w = 10
  return s
end)
-- items and fields of tables with a metatable that has no '__newindex', or has one
case("stores", function (it)
  local log = 0
  local a = setmetatable({}, {})
  for i = 1, 20 do a[i] = i end
  local b = setmetatable({}, {__newindex = function (t, k, v) log = log + k; rawset(t, k, -v) end})
  for i = 1, 20 do b[i] = i end
  local mt = {}
  local c, s = setmetatable({}, mt), 0
  for i = 1, 20 do
    c[i] = i; s = s + c[i]
    if i == 12 then mt.__newindex = function (t, k, v) rawset(t, k, 2 * v) end end
  end
  return #a, a[20], b[7], log, s
end)
-- '==' with a metatable
case("equal", function (it)
  local mt, n = {}, 0
  local a, b = setmetatable({}, mt), setmetatable({}, mt)
  for i = 1, 24 do
    if a == b then n = n + 1 end
    if i == 16 then mt.__eq = function () return true end end
  end
  return n
end)
