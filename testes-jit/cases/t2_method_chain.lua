-- tier 2: a method found where the class of the object and its parent have it
-- ('chain', stencils tm_mself): what they are changes in the middle of a loop,
-- each time in another way (points t2.chain.*)

local function classes ()
  local P = {}; P.__index = P
  function P:get (x) return self.v + x end
  function P:own (x) return self.v - x end
  local C = setmetatable({}, {__index = P}); C.__index = C
  function C:own (x) return self.v * x end
  return P, C
end

-- 'own' is of the class, 'get' of its parent
local function run (n, objs, at, change)
  local s, m = 0, #objs
  for i = 1, n do
    if i == at then change() end
    local o = objs[i % m + 1]
    s = s + o:get(i) + o:own(2)
  end
  return s
end

local other = function (self, x) return self.v * 1000 + x end
local changes = {
  none = function () end,
  object = function (P, C, o) o.get = other end,
  object2 = function (P, C, o) o.own = other end,
  class = function (P, C) C.own = other end,
  classget = function (P, C) C.get = other end,       -- was inherited
  classnil = function (P, C) C.own = nil end,         -- the parent's now
  parent = function (P, C) P.get = other end,
  meta = function (P, C) setmetatable(C, {__index = {get = other}}) end,
  metaindex = function (P, C) getmetatable(C).__index = {get = other, own = other} end,
  metafunc = function (P, C) getmetatable(C).__index = function () return other end end,
  index = function (P, C) C.__index = {get = other, own = other} end,
  indexnil = function (P, C) C.__index = nil end,     -- an error
  indexfunc = function (P, C) C.__index = function (o, k) return other end end,
  setmt = function (P, C, o)
    local D = {get = other, own = other}; D.__index = D; setmetatable(o, D)
  end,
  nomt = function (P, C, o) setmetatable(o, nil) end,  -- an error
  grow = function (P, C)  -- the nodes move
    for i = 1, 20 do C["f" .. i] = i; P["g" .. i] = i end
    C.own = other; P.get = other
  end,
  fill = function (P, C)  -- chained behind other keys
    for i = 1, 40 do if i % 7 ~= 0 then C["k" .. i] = other end end
    C.get = other
  end,
  notfunc = function (P, C)  -- called, but no Lua function
    P.get = setmetatable({}, {__call = function (_, o, x) return o.v + 2 * x end})
  end,
  cfunc = function (P, C) C.own = math.max; C.__lt = function () return false end end,
}
local names = {}
for k in pairs(changes) do names[#names + 1] = k end
table.sort(names)
for _, k in ipairs(names) do
  for _, at in ipairs {1, 77, 150} do
    local P, C = classes()
    local o = setmetatable({v = 3}, C)
    local ok, r = pcall(run, 200, {o}, at, function () changes[k](P, C, o) end)
    local ok2, r2 = pcall(run, 100, {o}, 0)
    print(k, at, ok, ok and r or "error", ok2 and r2 or "error")
  end
end

-- objects of two classes at one place: the same method or not
do
  local P, C = classes()
  local D = setmetatable({}, {__index = P}); D.__index = D
  D.own = C.own
  local a, b = setmetatable({v = 1}, C), setmetatable({v = 2, w = 1, z = 2}, D)
  print("same", run(300, {a, b}, 0), run(300, {a, a, a, b}, 0))
  D.own = other
  print("another", run(300, {a, b}, 0), run(300, {a, a, a, b}, 0))
end

-- a closure of the same function, but not the same one
do
  local function make (k)
    local C = {}; C.__index = C
    function C:get (x) return self.v * k + x end
    return C
  end
  local A, B = make(10), make(100)
  local function sum (n, o, p, at)
    local s = 0
    for i = 1, n do
      if i == at then o = p end
      s = s + o:get(i)
    end
    return s
  end
  local a, b = setmetatable({v = 1}, A), setmetatable({v = 1}, B)
  print("closures", sum(200, a, b, 0), sum(200, a, b, 150), sum(200, b, a, 90))
  A.get = B.get
  print(sum(200, a, b, 0))
end

-- the object is only in the place where the method goes: 'f():m()'
do
  local P, C = classes()
  local o, q = setmetatable({v = 5}, C), setmetatable({v = 6, get = other}, C)
  local list = {o, o, q}
  local function f (i, m) return list[i % m + 1] end
  local function sum (n, m) local s = 0
    for i = 1, n do s = s + f(i, m):get(i) + f(i, m):own(i) end return s end
  print("temporary", sum(200, 2), sum(200, 3))
end

-- no table at all, in the middle
do
  local P, C = classes()
  local o = setmetatable({v = 5}, C)
  local function sum (t) local s = 0
    for i = 1, #t do s = s + #tostring(t[i]:rep(2)) end return s end
  C.rep = function (self, n) return self.v * n end
  local t = {}
  for i = 1, 200 do t[i] = o end
  print("string", sum(t)); t[150] = "abc"; print(sum(t))
  t[160] = 12; print(pcall(sum, t))
end
