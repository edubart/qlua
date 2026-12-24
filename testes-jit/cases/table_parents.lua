-- methods and fields found in parent classes, without C (t_parents,
-- ljit_s_table.c): chains of any depth, what ends one, and everything that
-- may change in the middle of one; run by run.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function class(parent)
  local c = setmetatable({}, parent and {__index = parent})
  c.__index = c
  return c
end

local function chain(n)   -- the root and the class 'n' levels below it
  local A = class()
  function A:get(k) return self.x + k end
  function A:name() return "A" end
  A.const = 7
  local c, all = A, {A}
  for i = 1, n do c = class(c); all[#all + 1] = c end
  return A, c, all
end

for _, n in ipairs{0, 1, 2, 3, 9, 99, 100, 101, 102, 150} do
  case("parents.depth" .. n, function (it)
    local A, C = chain(n)
    local o, s = setmetatable({x = it}, C), 0
    for i = 1, 20 do
      s = s + o:get(i) + o.const
      if o.none then s = 0 end
    end
    return s, o:name(), o.none
  end)
end

-- different objects in turn, so that the method is looked up every time
case("parents.turns", function (it)
  local A, B = chain(1)
  local _, C = chain(3)
  function B:name() return "B" end
  function C:get(k) return -k end
  local os = {setmetatable({x = 1}, A), setmetatable({x = 2}, B),
              setmetatable({x = 3}, C), setmetatable({x = 4, get = A.name}, B)}
  local r = {}
  for i = 1, 24 do
    local o = os[(i + it) % 4 + 1]
    r[i] = tostring(o:get(i)) .. o:name() .. tostring(o.none)
  end
  return table.concat(r, " ")
end)

-- the chain changes while the loop runs
case("parents.change", function (it)
  local A, C, all = chain(4)
  local o, r = setmetatable({x = 1}, C), {}
  for i = 1, 40 do
    if i == 4 then all[3].get = function (s, k) return "three" .. k end end
    if i == 7 then all[3].get = nil end          -- a node with a nil value
    if i == 10 then A.none = "late" end
    if i == 12 then A.none = nil end
    if i == 14 then getmetatable(all[4]).__index = all[2] end   -- shorter
    if i == 16 then getmetatable(all[2]).__index = function (t, k)
        return k == "get" and function () return "fn" end or k .. "!" end end
    if i == 20 then getmetatable(all[2]).__index = "str" end    -- a string's
    if i == 24 then getmetatable(all[2]).__index = nil end      -- ends there
    if i == 28 then getmetatable(all[2]).__index = A end
    if i == 32 then setmetatable(all[2], nil) end
    if i == 36 then setmetatable(all[2], {__index = A}) end
    local ok, v = pcall(function () return o:get(i) end)
    r[#r + 1] = tostring(v) .. "/" .. tostring(o.none) .. "/" .. tostring(o.sub == string.sub)
  end
  return table.concat(r, " ")
end)

-- '__index' that is no table nor function, and a parent that is its own parent
case("parents.errors", function (it)
  local A, C, all = chain(2)
  local o, s = setmetatable({x = 1}, C), 0
  for i = 1, 10 do s = s + o:get(i) end
  getmetatable(all[2]).__index = 12
  local a, b = pcall(function () return o.none end)
  local c, d = pcall(function () return o:none() end)
  getmetatable(all[2]).__index = C
  local e, f = pcall(function () for i = 1, 10 do s = s + o.none end end)
  return s, a, b, c, d, e, f
end)

-- a metatable without '__index'; one that has it for a while
case("parents.nometa", function (it)
  local mt = {__name = "T"}
  local o, r = setmetatable({}, mt), {}
  for i = 1, 20 do
    r[i] = tostring(o.y)
    if i == 6 then mt.__index = {y = "yes"} end
    if i == 12 then mt.__index = nil end
    if i == 15 then mt.__index = setmetatable({}, {}) end
  end
  return table.concat(r, " ")
end)

-- globals of an environment that inherits
case("parents.env", function (it)
  local A, C = chain(2)
  A.g = 5
  local _ENV = setmetatable({x = 1}, C)
  local s = 0
  for i = 1, 20 do
    s = s + g + const + (none or 1)
    if i == 10 then g = 100 end
    if i == 15 then g = nil end
  end
  return s
end)
