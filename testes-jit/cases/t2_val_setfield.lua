-- t.name = v on tables of several shapes, on fields that are nil, and new fields
local shapes = {
  function (i) return {a = i} end,
  function (i) return {b = 1, a = i} end,
  function (i) return {c = 1, d = 2, e = 3, a = i} end,
  function (i) return {link = i, a = i} end,
  function (i) return {} end,
}
local function put (t, v, w)
  t.a = v; t.link = w
  return t.a
end
local s = 0
for i = 1, 900 do
  local t = shapes[i % 5 + 1](i)
  s = s + put(t, i % 7, i % 3 == 0 and t or nil)
  if t.link == t then s = s + 1 end
  put(t, 0.5, nil)
  if t.link ~= nil then s = s + 1000 end
end
print(s)
-- the order of new fields
local function list (t)
  local r = {}
  for k, v in next, t do r[#r + 1] = k .. "=" .. tostring(v) end
  table.sort(r)
  return table.concat(r, " ")
end
local function add (t, i) t.x = i; t.y = i % 2 == 0 and i or nil; t.z = i; return t end
for i = 1, 300 do
  local t = add(shapes[i % 3 + 1](i), i)
  if i % 60 == 0 then print(list(t)) end
end
-- a nil field and '__newindex', which comes and goes
local log = 0
local quiet, loud = {}, {__newindex = function (t, k, v) log = log + v; rawset(t, k, v) end}
local objs = {}
for i = 1, 8 do
  local t = shapes[i % 5 + 1](i)
  t.f = 1; t.f = nil
  objs[i] = i % 4 == 0 and t or setmetatable(t, quiet)
end
local function fill (n)
  for i = 1, n do
    local t = objs[i % 8 + 1]
    t.f = i; t.f = nil
  end
end
fill(600); print(log)
setmetatable(objs[3], loud); fill(80); print(log)
quiet.__newindex = loud.__newindex; fill(80); print(log)
quiet.__newindex = nil; setmetatable(objs[3], quiet); fill(80); print(log)
-- old tables get young values
local old = {}
for i = 1, 40 do old[i] = shapes[i % 4 + 1](i) end
collectgarbage()
for r = 1, 30 do
  for i = 1, 40 do put(old[i], r, {r + i}) end
  if r % 10 == 0 then collectgarbage("step") end
end
local n = 0
for i = 1, 40 do n = n + old[i].link[1] end
print(n)
-- a class table with methods, and a value that is no table
local class = {go = function () return 1 end}; class.__index = class
local obj = setmetatable({}, class)
local function def (t, f) t.go = f end
local k = 0
for i = 1, 300 do
  def(i % 3 == 0 and class or shapes[i % 5 + 1](i), function () return i end)
  k = k + obj:go()
end
print(k, pcall(def, 1, print))
-- t2.val.setvflags: a metamethod comes back by its name in a variable
local meta = {__eq = function () return true end}
local a, b = setmetatable({}, meta), setmetatable({}, meta)
local function name (t, k, v) t[k] = v end
local same = 0
for i = 1, 400 do
  name(i % 5 == 0 and meta or shapes[i % 4 + 1](i), "__eq", i % 2 == 0 and meta.__index or nil)
  if a == b then same = same + 1 end
  name(i % 5 == 1 and meta or shapes[i % 4 + 1](i), "__eq", function () return i % 3 > 0 end)
  if a == b then same = same + 1000 end
end
print(same)
