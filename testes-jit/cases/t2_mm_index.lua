-- Regions: '__index' functions whose code is inlined.  Each part first runs
-- with the objects the region is compiled for, then changes what its checks
-- and facts rely on.
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot = M.hot

local methods = {}
function methods.get (o, i) return o.v + i end
function methods.put (o, x) o.v = x end
function methods.len (o) return 7 end
local function index (t, k)
  local m = methods[k]
  if m then return m end
  if type(k) == "number" then return -k end
  return "no " .. k
end
local MT = {__index = index}
local function new (v, mt) return setmetatable({v = v}, mt or MT) end

local loopsrc = [[return function (a, b, n)
  local s = 0
  for i = 1, n do
    s = s + a:get(i) * b:get(1)
    a:put(i % 3)
    s = s - a:get(2) + b:get(i)
  end
  return s
end]]
local loop = load(loopsrc)()
hot("numbers", function () return loop(new(1), new(2), 20) end)
hot("floats", function () return loop(new(0.5), new(2.25), 20) end)
hot("same", function () local o = new(3); return loop(o, o, 20) end)

-- the object: a key of its own, another metatable, none, no table at all
local function other (t, k) return function (_, i) return 1000 end end
local late = {
  own = function () local o = new(5); o.get = function (_, i) return i end; return o end,
  table = function () return new(5, {__index = methods}) end,
  fn = function () return new(5, {__index = other}) end,
  event = function () return new(5, {__call = index}) end,
  nomt = function () return {v = 1, get = methods.get, put = methods.put} end,
  bare = function () return {v = 1} end,
  str = function () return "text" end,
  num = function () return 12 end,
  mt2 = function () return new(5, {__index = index, __name = "x", a = 1, b = 2}) end,
}
local lensrc = [[return function (a, n)
  local s = 0
  for i = 1, n do s = s + a:len() * i end
  return s
end]]
for _, k in ipairs{"own", "table", "fn", "event", "nomt", "bare", "str", "num", "mt2"} do
  local loop, lens = load(loopsrc)(), load(lensrc)()  -- (new ones)
  hot("late " .. k, function (it)
    return loop(it > 45 and late[k]() or new(it % 2), new(2), 10)
  end, 70)
  hot("len " .. k, function (it)
    return lens(it > 45 and late[k]() or new(it % 2), 10)
  end, 70)
end

-- a field, not a method; and the other ways of the function
local function fields (o, n)
  local s = ""
  for i = 1, n do s = s .. tostring(o.color) .. tostring(o.get == methods.get) end
  return s
end
hot("fields", function (it)
  methods.color = it % 20 == 7 and "red" or nil
  return fields(new(1), 4)
end, 80)
methods.color = nil

-- errors and frames inside, at a place where the region leaves
local boom = {}
local MTe = {__index = function (t, k)
  local x = boom[k]
  local y = x.z
  return y
end}
local function err (o, n)
  local s = 0
  for i = 1, n do s = s + o.f + o.f end
  return s
end
hot("error", function (it)
  boom.f = it ~= 60 and {z = it > 50 and "1" or 1} or nil
  local ok, e = xpcall(err, debug.traceback, setmetatable({}, MTe), 10)
  return ok, (tostring(e):gsub("\n.*\n%s*%[C%]: in function 'xpcall'.*", " ..."))
end, 80)

-- the function depends on an upvalue that the loop sets
local cur = {get = function () return 1 end}
local cur2 = {get = function () return 100 end}
local MTu = {__index = function (t, k) return cur[k] end}
local function setsup (o, n, at)
  local s, keep = 0, cur
  for i = 1, n do
    s = s + o:get()
    if i == at then cur = cur2 end
    s = s * 2 + o:get()
    cur = keep
  end
  return s
end
hot("upvalue", function (it)
  return setsup(setmetatable({}, MTu), 12, it > 40 and it % 12 or 0)
end, 90)

-- it depends on a field; numbers and other values are stored in it
local on = {get = function () return 1 end}
local off = {get = function () return 100 end}
local MTf = {__index = function (t, k)
  if t.flag then return on[k] end
  return off[k]
end}
local function setsfield (o, n, v)
  local s = 0
  for i = 1, n do
    o.flag = i
    s = s + o:get()
    o.flag = i + 1
    s = s * 2 + o:get()
    if i == 5 then o.flag = v end
    s = s * 2 + o:get()
  end
  return s % 1000003
end
hot("field", function (it)
  local v = 1
  if it > 40 then v = it % 3 == 1 and false or it % 3 end
  return setsfield(setmetatable({flag = 1}, MTf), 12, v)
end, 90)

-- it uses its key, or writes a parameter
local MTk = {__index = function (t, k)
  k = t.alias
  return methods[k]
end}
local function alias (o, n)
  local s = 0
  for i = 1, n do
    o.alias = i % 2 == 0 and "get" or "len"
    s = s + (o:foo(i) or 0)
    s = s * 2 + (o:foo(i) or 0)
  end
  return s
end
hot("alias", function () return alias(setmetatable({v = 1, alias = "get"}, MTk), 9) end)

-- what is above the frame, seen from a function called later
local function temps ()
  local r = {}
  for l = 1, 2 do
    for i = 1, 30 do
      local n, v = debug.getlocal(l + 1, i)
      if not n then break end
      r[#r + 1] = n .. "=" .. (type(v) == "function" and
        (v == index and "index" or v == methods.get and "get" or "f") or
        type(v) == "table" and "t" or tostring(v))
    end
  end
  return table.concat(r, " ")
end
local function probe ()
  local a, b, c, d
  return temps(1, 2, 3)
end
local function dead (o, n)
  local s = 0
  for i = 1, n do
    s = s + o:get(i) + o:get(i + 1)
  end
  return s, probe()
end
hot("dead slots", function () return dead(new(1), 15) end)

-- a yield inside of the function, or of what it calls
local wait
local MTy = {__index = function (t, k)
  local m = methods[k]
  if wait then m = wait(m) end
  return m
end}
hot("yield", function (it)
  wait = it > 40 and coroutine.yield or nil
  local co = coroutine.wrap(function (o) return "done", loop(o, o, 6) end)
  local r, x = co(setmetatable({v = 1}, MTy))
  local n = 0
  while r ~= "done" do n = n + 1; r, x = co(r) end
  return n, x
end, 70)

-- a function with an operation that has no form in registers, once its loop
-- runs again
local MTb = {__index = function (t, k)
  local s = 1
  for i = 1, 3 do s = s // 2 * 0.5 end
  if s < 9 then return methods[k] end
end}
local function bridged (a, n)
  local s, x, y = 0, 1, 2
  for i = 1, n do
    x = (x * 3 + i) % 1009; y = (y * 5 + x) % 1013; x = x + y * 2 - i
    y = y * 3 + x * 5 - i * 7; x = x * 2 + y * 3 + i; y = (y + x * 3) % 997
    s = s + a:len() * i + x + y
  end
  return s
end
local function room (d)  -- (tells the count of C calls)
  local ok, n = pcall(function () return room(d + 1) end)
  return ok and n or d
end
hot("bridge", function ()
  return bridged(setmetatable({v = 1}, MTb), 400), room(0)
end)

-- as deep as C calls may be nested: the function is one more
local deep = load(lensrc)()
for it = 1, 40 do deep(new(1), 20) end
local function level (d)
  if d > 0 then return select(2, pcall(level, d - 1)) end
  return select(2, pcall(function () local r = deep(new(1), 20); return r end))
end
for d = 185, 200 do print("depth", d, level(d)) end

-- metatables of other sizes: what is behind a small one is not looked at (4000:
-- so that the last ones are neighbours in memory)
local function sizes ()
  local Cl = {get = function () return 50 end}
  local small = {}
  for i = 1, 4000 do small[i] = {__index = i == 3900 and Cl or index} end
  local bad = 0
  for t = 1, 60 do
    local f = load([[return function (o, n)
      local s = 0
      for i = 1, n do s = s + i * 2 - o:get(1) * 2 end
      return s
    end]])()
    local mt = {}
    for i = 1, ({6, 14, 31, 27, 60, 13})[t % 6 + 1] do mt["k" .. t * 100 + i] = i end
    mt.__index = index
    local o = setmetatable({v = 1}, mt)
    for _ = 1, 3 do f(o, 40) end
    if f(setmetatable({v = 1}, small[3900]), 1) ~= -98 then bad = bad + 1 end
  end
  return bad
end
print("sizes", sizes())

-- objects whose '__index' functions differ, at the same place of their metatables
do
  local function one (t, k) return t.v end
  local function two (t, k) return #k end
  local function new (f) return setmetatable({v = 1}, {__index = f}) end
  local function run (l, n, k)
    local s = 0
    for i = 1, n do
      local o = l[i % #l + 1]
      s = s + o[k]
    end
    return s
  end
  local l = {new(one), new(one), new(one)}
  for i = 1, 20 do run(l, 100, "abc") end
  print(run(l, 100, "abc"))
  l[2] = new(two)
  print(run(l, 100, "abc"), run(l, 100, "abc"))
end
