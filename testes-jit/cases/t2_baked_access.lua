-- Accesses by a string key in regions, compiled for the place where the key was
-- (ljit_s_tm.c, 'bGETFIELD' to 'bSELF'), and what may be there later: another
-- table size, another key, no value, another kind of value.  The tables are in
-- slots that no register has.

local function set (...) return ... end

-- fields: any values, so that no type is expected
local function fields (o, n)
  local x, y
  for i = 1, n do
    x = o.name; o.last = x; y = o.other; o.other = x; o.last = y
  end
  return x, y, o.last, o.other
end
local function newobj () return {name = "n", other = "o", last = "l"} end
local o = newobj()
for _ = 1, 200 do fields(o, 5) end
print(fields(newobj(), 3))
-- the same size, other places; larger, smaller
print(fields({last = "l", other = "o", name = "n"}, 4))
for k = 1, 40 do
  local t = {["k" .. k] = 1, name = "n" .. k, other = "o", last = {k}}
  io.write(tostring(fields(t, 3)), " ")
  t = newobj(); for j = 1, k do t["x" .. j] = j end
  io.write(tostring(fields(t, 3)), " ")
end
print()
-- no value where one was, with and without '__index' and '__newindex'
local t = newobj(); t.name = nil
print(fields(t, 3))
t = newobj(); t.name = nil; t.last = nil
local log = {}
setmetatable(t, {__index = function (_, k) log[#log + 1] = k; return k .. "!" end,
                 __newindex = function (s, k, v) log[#log + 1] = k .. "="; rawset(s, k, v) end})
print(fields(t, 2))
print(table.concat(log, " "))
print(pcall(fields, 12, 2))
print(pcall(fields, nil, 2))

-- globals, also through another _ENV
local function globals (n)
  local r
  for i = 1, n do r = GA; GB = r end
  return r, GB
end
GA, GB = "a", "b"
for _ = 1, 200 do globals(5) end
GA = nil; print(globals(3))
GA = {}; print(globals(3) == GA)
for i = 1, 300 do _G["filler" .. i] = i end
GA = "after"; print(globals(3))
local env = setmetatable({}, {__index = function (_, k) return "I" .. k end})
debug.upvaluejoin(globals, 1, function () return env end, 1)
print(globals(3), rawget(env, "GB"))

-- methods
local C = {}; C.__index = C
function C.get (s) return s.v end
function C.add (s, x) s.v = s.v .. x; return s.v end
local function obj (v) return setmetatable({v = v}, C) end
local function calls (o, n)
  local r = ""
  for i = 1, n do r = r .. set(o:get()) .. set(o:add("+")) end
  return r
end
for _ = 1, 200 do calls(obj("v"), 5) end
print(calls(obj("w"), 3))
local a = obj("own"); a.get = function () return "mine" end
print(calls(a, 2))
for k = 1, 40 do                                -- objects of all sizes and orders
  a = obj("s" .. k); for j = 1, k do a["y" .. j] = j end
  assert(calls(a, 2) == calls(obj("s" .. k), 2))
end
print(pcall(calls, {v = "no metatable"}, 2))
print(calls({v = "x", get = C.get, add = C.add}, 2))
local D = {get = tostring, add = C.add}         -- a C function
local d = setmetatable({v = "d"}, {__index = D, __tostring = function () return "D!" end})
print(calls(d, 2))
print(calls(setmetatable({v = "f"}, {__index = function (_, k) return C[k] end}), 2))
local e = setmetatable({v = "e"}, {__index = setmetatable({}, C)})
print(calls(e, 2))                              -- in the parent class
for k = 1, 20 do                                -- metatables and classes of all sizes
  local M, K = {}, {}
  for j = 1, k do M["m" .. j] = {}; K["f" .. j] = print end
  M.__index = K; K.get, K.add = C.get, C.add
  assert(calls(setmetatable({v = "k"}, M), 2) == calls(obj("k"), 2))
end
print(pcall(calls, setmetatable({v = "e"}, {}), 1))
C.get = function () return "replaced" end
print(calls(obj("w"), 2))
C.get = nil
print(pcall(calls, obj("w"), 2))
C.get = setmetatable({}, {__call = function (_, s) return "called " .. s.v end})
print(calls(obj("w"), 1))
print(pcall(calls, "a string", 1))

-- one difference each, in code compiled anew: the same function in the place where
-- the method was, but not found by the rules
local first
local get = function (s, ...) return s.v end  -- (its call is not inlined)
local name                           -- (of the method; its place depends on it)
local function anew (o)
  local f = load("local t, r = ... local n = 0.5 " ..
    "for i = 1, 4 do r = t[i]:" .. name .. "(); n = n * n + n * i + i * i end return r")
  local c = {[name] = get}; c.__index = c
  local v = setmetatable({v = "v"}, c)
  for _ = 1, 100 do f({v, v, v, v}) end
  return (tostring((select(2, pcall(f, {v, v, v, o})))):match("[^:]*$"):gsub(name, "get"))
end
for i = 0, 63 do                     -- (keys in all orders)
  local k, x, r = "k" .. i // 8, "x" .. i % 8, {}
  name = "get" .. i * 7
  local function object (index, v)
    local M = {[k] = v}; M.__index = index
    r[#r + 1] = anew(setmetatable({v = #r}, M))
  end
  r[1] = anew(setmetatable({v = 1}, {[k] = {[name] = get, [x] = 1}, [x] = get}))  -- no '__index'
  object({[k] = get, [x] = 1}, get)  -- no method
  object(12, get); object("s", get); object(math.abs, get)
  object({[name] = "s", [x] = get}, get)
  if i == 0 or table.concat(r) ~= table.concat(first) then print(table.unpack(r)) end
  first = first or r
end

-- the method of a class, called and not inlined, is found where the last one
-- was (bSELF): the metatable has another key at the place of '__index' (point
-- t2.self.indexkey; one node: every key is at the same place)
do
  local function new (C, k) return setmetatable({v = 1}, {[k] = C}) end
  local function class (n)
    local big = {"local s = 0"}  -- (too long to be inlined)
    for i = 1, 60 do big[#big + 1] = "s = s * 3 % 1000 + x" end
    return {m = load("return function (self, x) " .. table.concat(big, " ") .. " return s * " .. n .. " end")()}
  end
  local C, D = class(1), class(1000)
  local function run (t, n)
    local s = 0.5
    for i = 1, n do s = s * 0.5 + t[i]:m(i) end
    return s
  end
  local t = {}
  for i = 1, 60 do t[i] = new(C, "__index") end
  for _ = 1, 60 do run(t, 60) end
  for _, k in ipairs{"__indey", "x", "__newindex", "__index"} do
    t[40] = new(D, k); print(k, pcall(run, t, 39), (pcall(run, t, 60)))
  end
end
