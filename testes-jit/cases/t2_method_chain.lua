-- tier 2: a method found where the class of the object and its parent have it
-- ('chain', stencils tm_mself): what they are changes in the middle of a loop,
-- each time in another way (points t2.chain.*)

local src = [[
local function classes ()
  local P = {}; P.__index = P
  function P.new (k)
    return {__index = 0, own = 0, new = 0, get = function (self, x) return self.v + x * k end}
  end
  P.get = P.new(1).get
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
return classes, run
]]
local classes, run = load(src, "=src")()

-- an error frees the CallInfos that a region with inlined calls needs
local function deep (n) return n == 0 and 0 or 1 + deep(n - 1) end

local other = function (self, x) return self.v * 1000 + x end

-- new functions, without versions for other changes.  Where keys are in a table
-- is different in each process, and for each name: many of them
local function fresh (i)
  local g, w = "g" .. i, "w" .. i * 31  -- (alike but for the first letter: hashes too)
  local classes, run = load((src:gsub("get", g):gsub("own", w)), "=src")()
  return classes, run, g, w
end

local changes = {
  none = function () end,
  object = function (P, C, o, g, w) o[g] = other end,
  object2 = function (P, C, o, g, w) o[w] = other end,
  class = function (P, C, o, g, w) C[w] = other end,
  classget = function (P, C, o, g, w) C[g] = other end,       -- was inherited
  classnil = function (P, C, o, g, w) C[w] = nil end,         -- the parent's now
  parent = function (P, C, o, g, w) P[g] = other end,
  meta = function (P, C, o, g, w) setmetatable(C, {__index = {[g] = other}}) end,
  metaindex = function (P, C, o, g, w) getmetatable(C).__index = {[g] = other, [w] = other} end,
  metafunc = function (P, C, o, g, w) getmetatable(C).__index = function () return other end end,
  index = function (P, C, o, g, w) C.__index = {[g] = other, [w] = other} end,
  indexnil = function (P, C, o, g, w) C.__index = nil end,     -- an error
  indexfunc = function (P, C, o, g, w) C.__index = function (o, k) return other end end,
  setmt = function (P, C, o, g, w)
    local D = {[g] = other, [w] = other}; D.__index = D; setmetatable(o, D)
  end,
  nomt = function (P, C, o, g, w) setmetatable(o, nil) end,  -- an error
  grow = function (P, C, o, g, w)  -- the nodes move
    for i = 1, 20 do C["f" .. i] = i; P["g" .. i] = i end
    C[w] = other; P[g] = other
  end,
  fill = function (P, C, o, g, w)  -- chained behind other keys
    for i = 1, 40 do if i % 7 ~= 0 then C["k" .. i] = other end end
    C[g] = other
  end,
  notfunc = function (P, C, o, g, w)  -- called, but no Lua function
    P[g] = setmetatable({}, {__call = function (_, o, x) return o.v + 2 * x end})
  end,
  cfunc = function (P, C, o, g, w) C[w] = math.max; C.__lt = function () return false end end,
}
local names = {}
for k in pairs(changes) do names[#names + 1] = k end
table.sort(names)
for _, k in ipairs(names) do
  for i, at in ipairs {1, 77, 150, 151, 152, 153, 154, 155} do
    local classes, run, g, w = fresh(i)
    local P, C = classes()
    local o = setmetatable({v = 3}, C)
    run(20, {o}, 0); run(20, {o}, 0)  -- (a region of the loop, then of all)
    deep(9)
    local ok, r = pcall(run, 200, {o}, at, function () changes[k](P, C, o, g, w) end)
    local ok2, r2 = pcall(run, 100, {o}, 0)
    print(k, at, ok, ok and r or "error", ok2 and r2 or "error")
  end
end

-- a node keeps its place, but gets another key, or another value with the same
-- bits; or another table has what the class had
do
  local function bits (v) return tonumber((string.format("%p", v))) end
  local ways = {
    function (P, C, g, o, z) C.__index = nil; C[z] = C end,
    function (P, C, g, o, z) C.__index = bits(C) end,
    function (P, C, g, o, z) local m = getmetatable(C); m.__index = nil; m[z] = P end,
    function (P, C, g, o, z) getmetatable(C).__index = bits(P) end,
    function (P, C, g, o, z) local f = P[g]; P[g] = nil; P[z] = f end,
    function (P, C, g, o, z) P[g] = bits(P[g]) end,
    function (P, C, g, o, z) C[g] = other end,
    function (P, C, g, o, z, obj)  -- the old class leads to the new one
      local D = setmetatable({}, getmetatable(C))
      for k in pairs(C) do D[k ~= "__index" and k or z] = other end
      C.__index = D; setmetatable(obj, D)
    end,
    function (P, C, g, o, z)  -- another parent of the same size
      getmetatable(C).__index = {[g] = other, [o] = other, [z] = other}
    end,
    function (P, C, g, o, z)  -- the same functions, other closures
      getmetatable(C).__index = P.new(100)
    end,
  }
  for way, f in ipairs(ways) do
    local res = {}
    for i = 1, 40 do
      local classes, run, g, w = fresh(i)
      local P, C = classes()
      for j = 1, i % 5 do C["f" .. i + j] = j end
      local o = setmetatable({v = 3}, C)
      run(20, {o}, 0); run(20, {o}, 0)
      f(P, C, g, w, "z" .. i * 17, o)
      deep(9)
      local ok, r = pcall(run, 20, {o}, 0)
      r = ok and r or "error"
      res[r] = (res[r] or 0) + 1
    end
    for r, n in pairs(res) do print("node", way, r, n) end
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
