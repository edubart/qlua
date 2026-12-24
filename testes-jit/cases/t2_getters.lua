-- '__index' and '__newindex' functions with tables of getters and setters: the
-- function and the getter are looked up once, and then only again when
-- something could have changed them (LY_MM, LY_GET in ljit_r_tr.c)
local function class (getters, setters)
  return {
    __index = function (t, k)
      local g = getters[k]
      if g then return g(t) end
      return rawget(t, "_" .. k)
    end,
    __newindex = function (t, k, v)
      local s = setters[k]
      if s then s(t, v) else rawset(t, k, v) end
    end,
    __name = "class"
  }, function (g, s) getters = g or getters; setters = s or setters end
end
local function make ()
  local get = {w = function (t) return t._w end, h = function (t) return t._h end,
               area = function (t) return t._w * t._h end}
  local set = {w = function (t, v) t._w = v; t._n = t._n + 1 end,
               h = function (t, v) t._h = v; t._n = t._n + 1 end}
  local mt, swap = class(get, set)
  return setmetatable({_w = 2, _h = 3, _n = 0}, mt), mt, get, set, swap
end

-- 'change' runs at turn 'at', behind a call that is there from the start
local function run (o, n, at, change)
  local s = 0
  for i = 1, n do
    o.w = i % 10
    o.h = o.w + 1
    s = s + o.area
    if i == at then change() end
    s = s + o.h * 2
  end
  return s, o._n
end
-- the change is a store of the loop itself
local function stores (o, tab, key, n, at, new)
  local s = 0
  for i = 1, n do
    s = s + o.w
    if i >= at then tab.w = new end
    s = s + o.w
  end
  return s
end
local function rawkey (o, n, at)  -- the object gets the field
  local s, p = 0, o
  for i = 1, n do
    s = s + p.zz
    if i == at then rawset(p, "zz", 7) end
    s = s + p.zz
  end
  return s
end

local N = 1500
print(run(make(), N, 0))
do local o, mt = make(); print(run(o, N, 1200, function ()
     mt.__index = function (t, k) return 5 end end)) end
do local o, mt, get = make(); print(run(o, N, 1200, function ()
     get.area = function () return 1 end end)) end
do local o, mt, get = make(); print(run(o, N, 1200, function ()
     get.h = nil end)) end
do local o, mt, get, set, swap = make(); print(run(o, N, 1200, function ()
     swap({w = get.h, h = get.w, area = get.area}) end)) end
do local o = make(); print(run(o, N, 1200, function () rawset(o, "h", 9) end)) end
do local o = make(); print(run(o, N, 1200, function ()
     setmetatable(o, {__index = function (t, k) return 4 end}) end)) end
do local o, mt, get = make()  -- the getter's table
   print(stores(o, get, "w", N, 1200, function (t) return 100 end)) end
do local o = make()           -- the object itself: '__newindex' runs
   print(stores(o, o, "w", N, 1200, 50)) end
do local o, mt, get = make(); get.zz = function () return 1 end
   print(rawkey(o, N, 1200)) end

-- the metamethod is replaced by a store of the loop
do
  local o, mt = make()
  local s, new = 0, function () return 3 end
  for i = 1, N do
    s = s + o.w
    if i >= 1200 then mt.__index = new end
    s = s + o.w
  end
  print(s)
end

-- an upvalue is set by the inlined function itself
do
  local a, b = {x = function () return 1 end}, {x = function () return 2 end}
  local cur, n = a, 0
  local o = setmetatable({}, {__index = function (t, k)
    local g = cur[k]
    n = n + 1
    if n % 100 == 0 then cur = (cur == a) and b or a end
    if g then return g(t) end
  end})
  local s = 0
  for i = 1, N do s = s + o.x * 3 + o.x end
  print(s, n)
end

-- two tables, one chosen by a jump between GETUPVAL and GETTABLE
do
  local a, b = {x = function () return 1 end}, {x = function () return 2 end}
  local flag = false
  local o = setmetatable({}, {__index = function (t, k)
    local g = (flag and a or b)[k]
    if g then return g(t) end
  end})
  local s = 0
  for i = 1, N do
    if i % 3 == 0 then flag = not flag end
    s = s + o.x * 3 + o.x
  end
  print(s)
end

-- objects of many classes: other closures of the same functions
do
  local os = {}
  for i = 1, 8 do
    local get = {v = function () return i end, w = function () return i * 10 end}
    os[i] = setmetatable({}, (class(get, {})))
  end
  local s = 0
  for i = 1, N do local o = os[i % 8 + 1]; s = s + o.v + o.w * o.v end
  print(s)
end

-- the parameter 'k' is changed before the lookup
do
  local get = {a = function () return 1 end, b = function () return 2 end}
  local o = setmetatable({}, {__index = function (t, k)
    if k == "c" then k = "b" end
    local g = get[k]
    if g then return g(t) end
  end})
  local s = 0
  for i = 1, N do s = s + o.a + o.c * 10 + o.b * 100 end
  print(s)
end

-- the upvalue is a local of the running loop
do  -- the tables of functions are locals of the loop's function
  local a, b = {x = function () return 1 end}, {x = function () return 2 end}
  local cur = a
  local o = setmetatable({}, {__index = function (t, k)
    local g = cur[k]
    if g then return g(t) end
  end})
  local s = 0
  for i = 1, N do
    s = s + o.x * 3
    cur = i % 7 < 3 and b or a
    s = s + o.x
  end
  print(s)
end
do  -- and changed by a function that is inlined, between the two
  local a, b = {x = function () return 1 end}, {x = function () return 2 end}
  local cur = a
  local o = setmetatable({}, {__index = function (t, k)
    local g = cur[k]
    if g then return g(t) end
  end})
  local function set (v) cur = v end
  local s = 0
  for i = 1, N do
    s = s + o.x * 3
    set(i % 7 < 3 and b or a)
    s = s + o.x
  end
  print(s)
end
do  -- or of a function that is no longer running
  local function pair ()
    local a, b = {x = function () return 1 end}, {x = function () return 2 end}
    local cur = a
    return setmetatable({}, {__index = function (t, k)
      local g = cur[k]
      if g then return g(t) end
    end}), function (v) cur = v end, a, b
  end
  local o, set, a, b = pair()
  local s, use = 0, {}
  for i = 1, N do use[i] = i < 1200 and a or b end
  for i = 1, N do
    s = s + o.x * 3
    set(use[i])
    s = s + o.x
    set(a)
  end
  print(s)
end
do  -- or by the function itself, between the upvalue and the lookup
  local function pair ()
    local a, b = {x = function () return 1 end}, {x = function () return 2 end}
    local cur, other = a, b
    return setmetatable({}, {__index = function (t, k)
      local c, d = cur, other
      cur = d; other = c
      local g = c[k]
      local h = cur[k]
      return g(t) * 10 + h(t)
    end})
  end
  local o, s = pair(), 0
  for i = 1, N do s = s * 3 % 1000003 + o.x + o.x * 2 end
  print(s)
end
