-- Regions: a method found on an object is a fact about it for the next
-- obj:name() on the same value.  What ends or must not carry over the fact.
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot = M.hot

local function class (base)
  local c = {}
  c.__index = c
  function c:get () return self.v end
  function c:add (n) return self.v + n end
  return setmetatable(c, base and {__index = base})
end
local A, B = class(), class()
function B:get () return -self.v end

local function two (a, b, n)
  local s, t = 0, ""
  for i = 1, n do
    s = s + a:get() * 3 + b:get()
    s = s + a:get() + b:add(i) + a:add(i)
  end
  return s
end
local a, b = setmetatable({v = 1}, A), setmetatable({v = 2.5}, A)
hot("same class", function () return two(a, b, 20) end)
hot("same object", function () return two(a, a, 20) end)
hot("other class", function () return two(a, setmetatable({v = 2}, B), 20) end)

-- the same Proto, other upvalues: the closure is what counts
local function mk (u)
  local C = {}
  C.__index = C
  function C:get () return u + self.v end
  return C
end
local function clos (x, y, n)
  local s = 0
  for i = 1, n do
    s = s + x:get()
    s = s * 2 + y:get()
    s = (s + x:get() + y:get()) % 1009
  end
  return s
end
local C1, C2 = mk(1), mk(100)
hot("closures", function (it)
  local x = setmetatable({v = it % 7}, it < 40 and C1 or C2)
  return clos(x, setmetatable({v = 1}, C1), 30) - it % 7 * 0
end, 80)

-- the method, or the class, is replaced between two calls in the loop
local swap, D = 0, class()
local g1, g2 = D.get, function (self) return self.v * 1000 end
local function replaced (o, n, at)
  local s = 0
  for i = 1, n do
    s = s + o:get()
    if i == at then D.get = g2 end
    s = s + o:get()
    if i == at then D.get = g1 end
  end
  return s
end
local o = setmetatable({v = 1}, D)
hot("replaced", function (it) return replaced(o, 20, it > 40 and 7 or 0) end, 90)
local function shadowed (o, n, at)
  local s = 0
  for i = 1, n do
    s = s + o:get()
    if i == at then o.get = g2 end
    s = s + o:get()
    if i == at then o.get = nil end
  end
  return s
end
hot("shadowed", function (it) return shadowed(o, 20, it > 40 and 7 or 0) end, 90)

-- the variable gets another object
local function moved (x, y, n)
  local s = 0
  for i = 1, n do
    s = s + x:get()
    x, y = y, x
    s = s * 2 + x:get()
    s = (s + y:get()) % 1009
  end
  return s
end
hot("moved", function (it)
  return moved(a, setmetatable({v = 2}, it > 40 and B or A), 21)
end, 90)
