-- fields of objects of several layouts: read and stored where the key is, by the inline
-- cache, or not again; and what must be read again
local C = {kind = "c", w = 1}; C.__index = C
local D = {kind = "d", w = 2}; D.__index = D

local function objects (n)
  local t = {}
  for i = 1, n do
    local o = {a = i, b = i * 2, n = 0}
    if i % 3 == 0 then o.left = o end
    if i % 4 == 0 then o.right = i end
    if i % 5 == 0 then o.left = nil; o.left = {a = -i, b = 0} end
    if i % 7 == 0 then o.zz = i; o.yy = i; o.left = nil end
    t[i] = setmetatable(o, C)
  end
  return t
end

local function run (name, f)
  local t, r = objects(60), {}
  for k = 1, 60 do r[#r % 6 + 1] = f(t, k) end
  for i = 1, #r do r[i] = tostring(r[i]) end
  local s = 0
  for i = 1, #t do
    local o = t[i]
    s = s + o.a + (rawget(o, "b") or 7) + (o.left and o.left.a or 3) + (o.right or 5) + o.n
  end
  print(name, table.concat(r, " "), s)
end

run("read", function (t)
  local s = 0
  for i = 1, #t do
    local o = t[i]
    if o.left and o.left.a > 5 then s = s + o.left.a end
    s = s + o.b + (o.right or 1)
  end
  return s
end)

-- a store between two reads, to the same object at times
run("alias", function (t, k)
  local s = 0
  for i = 1, #t do
    local o, p = t[i], t[i % 3 == 0 and i or 1]
    local x = o.left
    p.left = (i + k) % 2 == 0 and o or nil
    local y = o.left
    s = s + (x and x.a or 1) * 2 + (y and y.a or 1)
  end
  return s
end)

-- what is inherited changes: in the class, by another class, by a field of its own
run("class", function (t, k)
  local s = 0
  for i = 1, #t do
    local o = t[i]
    local x = o.w
    C.w = i + k
    s = s + x * 2 + o.w
  end
  return s
end)
C.w = 1
run("metatable", function (t, k)
  local s = 0
  for i = 1, #t do
    local o = t[i]
    local x, l = o.w, o.left
    setmetatable(o, (i + k) % 3 == 0 and D or C)
    s = s + x * 2 + o.w + (l and l.a or 0)
  end
  return s
end)
run("own", function (t, k)
  local s = 0
  for i = 1, #t do
    local o = t[i]
    local x = o.w
    if (i + k) % 5 == 0 then rawset(o, "w", k) end
    local y = o.w
    if (i + k) % 7 == 0 then o.w = nil end
    s = s + x * 4 + y * 2 + o.w
  end
  return s
end)

-- stores of other types, of nil, of new objects (which the collector must see)
run("store", function (t, k)
  for i = 1, #t do
    local o = t[i]
    o.n = o.n + 1
    if (i + k) % 6 == 0 then o.left = {a = k, b = k} elseif (i + k) % 11 == 0 then o.left = nil end
    if (i + k) % 9 == 0 then o.right = k + 0.5 end
  end
  if k % 20 == 0 then collectgarbage() end
  return t[k].left and t[k].left.a
end)

-- a new field goes to '__newindex'
local log = {}
local N = {__newindex = function (o, k, v) log[#log + 1] = k .. v; rawset(o, k, v) end}
run("newindex", function (t, k)
  for i = 1, #t do
    local o = t[i]
    if k == 50 and i % 8 == 1 then setmetatable(o, N) end
    if k > 40 and i % 8 == 1 then o.right = nil end
    o.right = i + k
  end
  return #log
end)
print(#log, log[1], log[#log])

-- a loop that changes its object, and its class in a function that is inlined
local function next_ (o) return o.left or false end
run("walk", function (t, k)
  local s = 0
  for i = 1, #t do
    local o, n = t[i], 0
    while o and n < 5 do
      if o.left then s = s + o.left.b; o.left.b = o.left.b % 100 + 1; s = s + o.left.b end
      o = next_(o); n = n + 1
    end
  end
  return s
end)

-- the name comes from the caller, where it is a constant
local function field (o, k) return o[k] end
run("name", function (t)
  local s = 0
  for i = 1, #t do
    local l = field(t[i], "left")
    s = s + field(t[i], "b") + (l and field(l, "a") or 0) + field(t[i], "w")
  end
  return s
end)

-- methods of classes that have more keys than places, with the same names in objects
local names = {}
for i = 1, 40 do names[i] = "m" .. i end
local function class (from, to)
  local c = {}
  for i = from, to do c[names[i]] = function (o, x) return o.a + x + i * from end end
  c.__index = c
  return c
end
local classes = {}
for i = 1, 12 do classes[i] = class(i, i + 13) end  -- (all of 16 places, in other orders)
run("methods", function (t, k)
  local s = 0
  for i = 1, #t do
    local o = setmetatable(t[i], classes[(i + k) % 12 + 1])
    s = s + o:m13(k)
    if (i + k) % 13 == 0 then rawset(o, "m13", function (_, x) return x end) end
    s = s + o:m13(1)
    rawset(o, "m13", nil)
  end
  return s
end)

-- one class, but objects of several layouts, with a method of their own at times
function C:get (x) return self.a + x end
run("method", function (t, k)
  local s = 0
  for i = 1, #t do s = s + t[i]:get(k) end
  for i = 1, #t do
    local o = t[i]
    if k > 30 and (i + k) % 10 == 0 then rawset(o, "get", function (_, x) return -x end) end
    s = s + o:get(1)
    if k == 35 then rawset(o, "get", false); rawset(o, "get", nil) end
    if k > 45 and i == 9 then setmetatable(o, {__index = {get = function () return 1000 end}}) end
    s = s + o:get(2)
  end
  if k == 55 then C.get = function (o, x) return x end end
  return s
end)
-- one object, many keys that are not always at their place, or missing
do
  local N = {}; N.__index = N
  local objs, s = {}, 0
  for i = 1, 40 do
    local o = setmetatable({x = i, y = i, g = 0}, N)
    if i % 3 == 0 then o.closed = false; o.opened = false
    elseif i % 3 == 1 then o.opened = false; o.closed = i % 2 == 0 end
    o.h = 1; objs[i] = o
  end
  local function each (l)
    for i, n in ipairs(l) do
      if not n.closed then
        if not n.opened then n.g = i; n.h = nil end
        if n.x + n.y > 3 then s = s + n.g end
        n.h = 2; n.last = i % 5
      end
    end
  end
  for _ = 1, 100 do each(objs) end
  print(s, objs[1].last, objs[4].last, objs[3].h, objs[4].h)
end
