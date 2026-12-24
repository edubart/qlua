-- Methods that compiled code relies on, of classes whose changes are watched
-- ('luaH_changed', ltable.c; 'tr_leadsto1', ljit_s_t2.c): every way to change
-- one between two turns of a loop is seen by the next call.
collectgarbage("incremental")

local function class (f)
  local C = {name = 1, get = f}
  C.__index = C
  return C
end
local function one (o) return o.x end
local function two (o) return o.x * 2 end
local function three (o) return o.x * 3 end

local function run (o, n)
  local s = 0
  for i = 1, n do s = s + o:get() + i % 3 end
  return s
end
-- the same with a change every 'k' turns, by the function 'f'
local function mixed (o, n, k, f)
  local s = 0
  for i = 1, n do
    s = s + o:get()
    if i % k == 0 then f(i // k) end
  end
  return s
end

local fs = {one, two, three}
local C, o
local key = "get"
local ways = {
  field = function (i) C.get = fs[i % 3 + 1] end,
  key = function (i) C[key] = fs[i % 3 + 1] end,
  raw = function (i) rawset(C, "get", fs[i % 3 + 1]) end,
  index = function (i) o.x = i; getmetatable(o).__index = {get = fs[i % 3 + 1]} end,
  indexkey = function (i)
    local k = "__index"
    getmetatable(o)[k] = {get = fs[i % 3 + 1], n = i}
  end,
  same = function (i) C.__index = C; C.get = C.get end,
  meta = function (i) setmetatable(o, {__index = {get = fs[i % 3 + 1]}}) end,
  own = function (i) o.get = i % 2 == 0 and fs[i % 3 + 1] or nil end,
  grow = function (i) C["k" .. i] = i; C.get = fs[i % 3 + 1] end,
  remove = function (i)
    C.get = nil
    print(pcall(run, o, 1))
    C.get = fs[i % 3 + 1]
  end,
  number = function (i)
    C.get = i
    print(pcall(run, o, 1))
    C.get = fs[i % 3 + 1]
  end,
  copy = function (i) table.move({fs[i % 3 + 1]}, 1, 1, 1, setmetatable({},
             {__newindex = function (_, _, v) C.get = v end})) end,
}
local names = {}
for k in pairs(ways) do names[#names + 1] = k end
table.sort(names)
for _, k in ipairs(names) do
  C = class(one); o = setmetatable({x = 3}, C)
  local a, b = run(o, 300), mixed(o, 600, 50, ways[k])
  print(k, a, b, run(o, 300))
  C = class(two); o = setmetatable({x = 5}, C)
  print(k, mixed(o, 40, 1, ways[k]))
end

-- a store in the loop itself: at its place in a register, in the stack, and of
-- a global of an environment that is a class
local function swap (o, C, n)
  local s = 0
  for i = 1, n do
    s = s + o:get()
    C.get = (i & 1 == 0) and one or two
    C.count = (C.count or 0) + 1
  end
  return s
end
C = class(one); o = setmetatable({x = 1}, C)
print(swap(o, C, 500), C.count)

do
  local env = setmetatable({one = one, two = two}, {__index = _G})
  env.__index = env
  local f = load([[
    function get (o) return o.x end
    local function run (o, n)
      local s = 0
      for i = 1, n do
        s = s + o:get()
        if i % 100 == 0 then get = (i % 200 == 0) and one or two end
        if i % 150 == 0 then __index = (i % 300 == 0) and _ENV or {get = two} end
      end
      return s
    end
    return run]], "env", "t", env)()
  print(f(setmetatable({x = 2}, env), 1000))
end

-- callbacks that change: functions in fields of tables that are no classes
do
  local t = {f = one, x = 1}
  local s = 0
  for i = 1, 1000 do
    s = s + t.f(t)
    t.f = (i % 3 == 0) and two or one
  end
  print(s)
end

-- (a loop of its own for each part below: one that knows no other class)
local function newrun ()
  return load([[local o, n = ...
    local s = 0
    for i = 1, n do s = s + o:get() + i % 3 end
    return s]], "run")
end
-- '__index' gets another table by a store that has run often
do
  local run = newrun()
  local a, b = {get = one}, {get = two}
  local mt = {__index = a}
  local o = setmetatable({x = 3}, mt)
  for i = 1, 20 do run(o, 200) end
  local mts = {}
  for i = 1, 3000 do mts[i] = {__index = a} end
  mts[#mts + 1] = mt
  print(run(o, 200))
  for i = 1, #mts do mts[i].__index = b end
  print(run(o, 200))
end

-- the same for the method, a store that replaced other values until then: in
-- tables of one layout, and of two
for layouts = 1, 2 do
  local run = newrun()
  local function new (get, i)
    local C = {name = 1, get = get}
    if i % layouts == 1 then C = {a = 1, b = 2, c = 3, d = 4, get = get} end
    C.__index = C
    return C
  end
  local C = new(one, 0)
  local o = setmetatable({x = 3}, C)
  for i = 1, 20 do run(o, 200) end
  local set = load("local cs, v = ... for i = 1, #cs do cs[i].get = v end")
  local cs = {}
  for i = 1, 6000 do cs[i] = new(false, i) end
  set(cs, true)
  cs[#cs + 1] = C
  print(run(o, 200))
  set(cs, two)
  print(run(o, 200))
end

-- a key that is there without a value: '__newindex' is asked
for layouts = 1, 2 do
  local log = {}
  local mt = {__newindex = function (t, k, v) log[#log + 1] = v end}
  local ts = {}
  for i = 1, 6000 do
    ts[i] = setmetatable(i % layouts == 1 and {a = 1, b = 2, c = 3, d = 4, get = 5}
                         or {name = 1, get = 5}, mt)
  end
  local set = load("local ts, v = ... for i = 1, #ts do ts[i].get = v end")
  set(ts, 1)
  ts[#ts].get = nil; ts[#ts - 1].get = nil
  set(ts, 2)
  print(#log, log[1], ts[#ts].get, ts[1].get)
  local k = "get"
  ts[#ts].get = nil; ts[#ts - 1].get = nil
  for i = 1, #ts do ts[i][k] = i end
  print(#log, log[3], ts[#ts].get, ts[1].get)
end

-- a class dies, and another one, with another method, comes to its place
do
  local run = newrun()
  local o = setmetatable({x = 1}, class(one))
  local place = string.format("%p", getmetatable(o))
  for i = 1, 20 do run(o, 200) end
  o = nil
  collectgarbage(); collectgarbage("stop")
  local t = {}
  for i = 1, 3000 do
    t[i] = class(two)
    if string.format("%p", t[i]) == place then break end
  end
  print(run(setmetatable({x = 1}, t[#t]), 200))
  collectgarbage("restart")
end

-- a weak class loses its method (all other classes are gone by then; C calls
-- the loop, so that its function is a region of its own)
collectgarbage(); collectgarbage()
do
  local C = setmetatable({}, {__mode = "v"})
  C.__index = C
  local function make (n) return function (o) return o.x + n end end
  local strong = {make(7)}  -- (its code outlives it)
  C.get = strong[1]
  local object = setmetatable({x = 1}, C)
  local function run ()
    local o, s = object, 0
    for i = 1, 10 do s = s + o:get() + i % 3 end
    return s
  end
  string.gsub(("x"):rep(3000), "x", run)
  print(run())
  strong[1] = nil
  collectgarbage(); collectgarbage()
  local function deep (n) return n > 0 and 1 + deep(n - 1) or 0 end
  deep(20)  -- (the collections freed the CallInfos that a region wants)
  print(rawget(C, "get"), pcall(run))
  C.get = one
  print(run())
end
