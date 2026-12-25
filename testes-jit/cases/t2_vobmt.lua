-- objects with a metatable that need no table: operators, methods, inherited fields;
-- classes that differ by the way, and what makes them real
local setmetatable, getmetatable = setmetatable, getmetatable
local function class (name)
  local C = {name = name, scale = 0.25}
  C.__index = C
  local function new (x, y) local r = setmetatable({x = x, y = y}, C) return r end
  C.new = new
  C.__add = function (a, b) return new(a.x + b.x, a.y + b.y) end
  C.__mul = function (a, s) return new(a.x * s, a.y * s) end
  C.__unm = function (a) return new(-a.x, -a.y) end
  C.__lt = function (a, b) return a.x < b.x end
  C.__le = function (a, b) return a.y <= b.y end
  function C:dot (b) return self.x * b.x + self.y * b.y end
  function C:who () return self.name end
  return C
end
local A, B = class("A"), class("B")
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do
    if type(t[i]) == "table" then
      local m = getmetatable(t[i])
      t[i] = tostring(t[i].x) .. "/" .. tostring(rawget(t[i], "y")) .. "/" ..
             (m == A and "A" or m == B and "B" or tostring(m and m.tag))
    else t[i] = tostring(t[i]) end
  end
  print(table.concat(t, " "))
end

-- one that lasts over the turns
local function vectors (n, p, at)
  local new = A.new
  local acc, s, last = new(0.0, 0.0), 0.0
  for i = 1, n do
    local d = new(i * 0.5, i - 0.5)
    acc = acc + d * 0.25
    s = s + d:dot(p) + d.scale
    if -d < acc then s = s + 1 end
    if acc <= d then s = s + 2 end
    if d == acc or d ~= d then s = s + 100 end
    if i == at then last = acc end
  end
  return s, acc, last
end
for r = 1, 8 do show(vectors(60, B.new(1.5, 2.5), r * 5)) end

-- the class depends on the way, or changes from turn to turn
local function ways (n, C, D, k)
  local s, o, old = 0, C.new(0, 0), nil
  for i = 1, n do
    local v
    if i % k == 0 then v = setmetatable({x = i, y = 1}, C)
    else v = setmetatable({x = i, y = 2}, D) end
    s = s .. v:who()
    o = setmetatable({x = o.x + 1, y = i}, i % 7 == 0 and D or C)
    if o.name ~= "A" then s = s .. "!" end
    s = #s > 30 and s:sub(-20) or s
  end
  return s, o
end
for r = 1, 8 do show(ways(40, A, B, r % 3 + 2)) end
for r = 1, 8 do show(ways(40, r % 2 == 0 and A or B, B, 3)) end
local function swap (n, C, D)
  local o, s = setmetatable({x = 0}, C), 0
  for i = 1, n do
    s = s + (o.name == "A" and 1 or 10)
    o = setmetatable({x = i}, D)
  end
  return s, o
end
for r = 1, 8 do show(swap(30, A, r < 5 and A or B)) end

-- metamethods that such an object may have
local function events (n, M, key, how)
  local s = 0
  for i = 1, n do
    local o = setmetatable({x = i, y = nil}, M)
    if how == 1 then s = s + (o.y or 0.5)
    elseif how == 2 then o.z = i; s = s + (rawget(o, "z") or 1000)
    elseif how == 3 then s = s + #o
    elseif how == 4 then s = s + (o == setmetatable({x = i}, M) and 1 or 0)
    elseif how == 5 then s = s + (o[1] or 3)
    elseif how == 6 then o.y = 2; o.y = nil; o.y = i; s = s + (rawget(o, "y") or 5)
    else local p = setmetatable(o, i > 15 and M or nil); s = s + (getmetatable(p) and 1 or 0) end
  end
  return s
end
local Ms = {
  {tag = 1}, {tag = 2, __index = {y = 7, [1] = 4}}, {tag = 3, __index = function (t, k) return k == "y" and 8 or 9 end},
  {tag = 4, __newindex = function (t, k, v) rawset(t, k, v * 2) end}, {tag = 5, __len = function () return 6 end},
  {tag = 6, __eq = function (a, b) return a.x == b.x end}, {tag = 7, __metatable = false},
}
for how = 1, 7 do
  local r = {}
  for k, M in ipairs(Ms) do
    for t = 1, 3 do r[k] = tostring(select(2, pcall(events, 30, M, "y", how))):gsub("^.-:%d+: ", "") end
  end
  print(how, table.concat(r, " "))
end

-- a table that got its metatable late; a finalizer; methods that change
local function late (n, M, t)
  local s, o = 0
  for i = 1, n do
    o = {x = i, y = 1}
    t[i & 7] = o
    s = s + (o.tag or 0)
    setmetatable(o, M)
    s = s + (o.tag or 0)
  end
  return s, o
end
local T = {tag = 3}; T.__index = T
for r = 1, 8 do show(late(30, r == 7 and A or T, {})) end
local closed = 0
local F = {__gc = function () closed = closed + 1 end}
local function final (n) for i = 1, n do local o = setmetatable({x = i}, F) end end
for r = 1, 6 do final(20) end
collectgarbage(); collectgarbage(); print(closed)
local function change (n, at)
  local s = 0
  for i = 1, n do
    local o = A.new(i, i)
    s = s + #o:who()
    if i == at then A.who = function () return "longer" end end
  end
  return s
end
for r = 1, 6 do print(change(30, r == 4 and 11 or 0)) end
