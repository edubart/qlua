-- tier 2: one section per check or decision of the region compiler
-- (ljit_r_tr.c, ljit_s_tm.c) that no other case needs; the mutation point is
-- named at each.  Loops are compiled at their first run (threshold 0), so
-- the first argument set is what a region was compiled for and the later ones
-- fail its checks.  Every value is printed.

-- t2.fact.slot: a function known to be in a local (a closure to inline, a
-- builtin), the local then assigned from an array
local function inc(x) return x + 1 end
local function dbl(x) return x * 100 end
local floor, ceil = math.floor, math.ceil
local function store(t, u, n, x)
  local s = 0
  for i = 1, n do
    local f = t[i]
    s = s + f(i * x)
    f = u[i]
    s = s + f(i * x)
  end
  return s
end
local function fill(a, b)
  local t = {}
  for i = 1, 60 do t[i] = (i > 30 and i % 3 == 0) and b or a end
  return t
end
for r = 1, 2 do
  print("store", store(fill(inc), fill(inc), 60, 1), store(fill(inc), fill(inc, dbl), 60, 1))
end
local function storeb(t, u, n, x)  -- (the same for builtins)
  local s = 0
  for i = 1, n do
    local f = t[i]
    s = s + f(i * x)
    f = u[i]
    s = s + f(i * x)
  end
  return s
end
for r = 1, 2 do
  print("storeb", storeb(fill(floor), fill(floor), 60, 0.3),
        storeb(fill(floor), fill(floor, ceil), 60, 0.3))
end

-- t2.fact.bridge: a builtin in an upvalue or a local, replaced by a function
-- that the loop calls between two calls of it
local G = floor
local function setG(i, at) if i == at then G = ceil end end
local function setl(i, at)
  if i == at then
    for k = 1, 20 do
      if debug.getlocal(2, k) == "f" then debug.setlocal(2, k, ceil) end
    end
  end
end
local function bridge(n, at)
  local s = 0
  for i = 1, n do
    s = s + G(i * 0.3) * 2 - i
    setG(i, at)
    s = s + G(i * 0.7) * 3 + i
  end
  return s
end
local function bridgel(n, at)
  local f = floor
  local s = 0
  for i = 1, n do
    s = s + f(i * 0.3) * 2 - i
    setl(i, at)
    s = s + f(i * 0.7) * 3 + i
  end
  return s
end
for r = 1, 3 do
  G = floor; print("bridge", r, bridge(50, 0), bridge(50, 21), bridgel(50, 0), bridgel(50, 21))
end

-- t2.bk.getnil, t2.bk.setnil: a field of any type whose node is there with
-- no value goes to the metamethods; and a number stored over one of
-- the other type
local mt = {__index = function (_, k) return "index " .. k end,
            __newindex = function (t, k, v) rawset(t, k, "newindex " .. tostring(v)) end}
local function getf(t, n)
  local r
  for i = 1, n do r = t[i].name end
  return r
end
local function setf(t, v, n)
  for i = 1, n do t[i].name = v end
  return t[1].name, t[n].name
end
local function setn(t, v, n)
  for i = 1, n do v = v + 1; t[i].num = v end
  return t[1].num, t[n].num
end
local function objs(n, last)
  local t = {}
  for i = 1, n do t[i] = {name = "n" .. i, num = i} end
  if last then t[n].name = nil; t[n].num = last; setmetatable(t[n], mt) end
  return t
end
print("getf", getf(objs(20), 20), getf(objs(20, 1), 20))
print("setf", setf(objs(20), "v", 20))
print("setf", setf(objs(20, 1), "w", 20))
print("setn", setn(objs(20), 0, 20))
print("setn", setn(objs(20, 1.5), 0, 20))
print("setn", setn(objs(20, "x"), 0.5, 20))

-- t2.bk.key: full tables of two nodes: wherever the first ones have their key
-- 'a', the last one has another key
local function getk(t, n)
  local s = 0
  for i = 1, n do s = s + t[i].a end
  return s
end
local function setk(t, n)
  for i = 1, n do t[i].a = i end
  return t[n].a, t[n].b, t[n].c, t[n].d
end
local function pairsof(n, last)
  local t = {}
  for i = 1, n do t[i] = {a = i, b = -i} end
  t[n] = last
  return t
end
do
  local mt = {__index = function () return 1000 end}
  print("key", getk(pairsof(20, {a = 1, b = 2}), 20),
        getk(pairsof(20, setmetatable({c = 2, d = 3}, mt)), 20))
  print("key", setk(pairsof(20, {a = 1, b = 2}), 20))
  print("key", setk(pairsof(20, {c = 2, d = 3}), 20))
end

-- t2.inl.top, t2.rw.top: a store of an inlined callee into a field that is
-- there with no value puts its table at the top of the callee's frame: not
-- over a local of the loop, but over a temporary that held a value which its
-- local may still have to get
local function put(o, v) o.x = v end
local function top(o, n)
  local a, b, c, d, e, f, g, h = 1, 2, 3, 4, 5, 6, 7, 8
  local s = 0
  for i = 1, n do
    put(o, i)
    s = s + o.x + a + b + c + d + e + f + g + h
    a, b, c, d, e, f, g, h = b, c, d, e, f, g, h, a
    put(o, nil)
  end
  return s, a, b, c, d, e, f, g, h
end
local function top5(o, n)
  local a, b, c, d, e = 1, 2, 3, 4, 5
  local s = 0
  for i = 1, n do
    put(o, i)
    s = s + o.x + a + b + c + d + e
    a, b, c, d, e = b, c, d, e, a
    put(o, nil)
  end
  return s, a, b, c, d, e
end
-- (tables of two sizes: the store looks its field up, as the other form,
-- with the node's offset in the code, never writes that slot)
for i = 1, 10 do put({x = 1}, i); put({x = 1, y = 2, z = 3, w = 4, v = 5}, i) end
for r = 1, 2 do
  print("top", top({x = 1, y = 2}, 50))
  print("top", top5({x = 1, y = 2}, 51))
end

-- t2.entry.chk: more tables than registers: after a call, which may have
-- changed any of them, those that stay in memory are checked there, and then
-- used through a scratch register (which numbers without a register need)
-- (a long string: taken for a table, its length is the address of the array)
local LONG = ("string"):rep(20)
debug.setmetatable("", {__index = function (s, k) return k * 1000 end})
local function setp(k)
  if k > 0 then debug.setlocal(2, k, LONG) end
end
local function many(a, b, c, d, e, f, g, h, n, k)
  local s, p, q, r, u = 0, 1, 2, 3, 4
  for i = 1, n do
    s = s + a[i] + b[i] + c[i] + d[i] + e[i] + f[i] + g[i] + h[i]
    p = p + q; q = q ~ r; r = r + u; u = u ~ p; s = s + (p & 15)
    s = s + a[i + 1] + b[i + 1] + c[i + 1] + d[i + 1] + e[i + 1] + f[i + 1] + g[i + 1] + h[i + 1]
    if i % 7 == 0 then setp(i == 21 and k or 0) end
  end
  return s, p, q, r, u
end
do
  local t = {}
  for i = 1, 60 do t[i] = i end
  for k = 0, 8 do
    print("many", k, many(t, t, t, t, t, t, t, t, 50, k))
  end
end
debug.setmetatable("", {__index = string})

-- t2.upv.barrier: a new table stored into a (closed) upvalue that the
-- collector has already visited stays alive
do
  local function make()
    local U = {0}
    return function (t, n)
      local s = 0
      for i = 1, n do
        s = s + i
        U = t[i]
      end
      return s
    end, function () return U end
  end
  local setu, getu = make()
  local t = {}
  for i = 1, 30 do t[i] = {i} end
  setu(t, 30); setu(t, 30)
  collectgarbage("generational")
  for r = 1, 5 do
    for i = 1, 30 do t[i] = false end
    collectgarbage(); collectgarbage()     -- the upvalue is old
    for i = 1, 30 do t[i] = {r * 100 + i} end
    setu(t, 30)
    for i = 1, 30 do t[i] = false end
    collectgarbage("step"); collectgarbage("step")
    local fill = {}
    for i = 1, 200 do fill[i] = {-i} end
    print("barrier", r, type(getu()), getu()[1])
  end
  collectgarbage("incremental")
end

-- t2.upv.store: two upvalues that are one variable: a store into one changes
-- the function (a closure to inline, a builtin) known to be in the other
do
  local P, Q = inc, inc
  local function both(t, n, x)
    local s = 0
    for i = 1, n do
      s = s + P(i * x) * 2
      Q = t[i]
      s = s + P(i * x) * 3 + i
    end
    return s
  end
  local names = {}
  for i = 1, 5 do names[debug.getupvalue(both, i) or 0] = i end
  print("both", both(fill(inc), 60, 1), both(fill(inc, dbl), 60, 1))
  debug.upvaluejoin(both, names.P, both, names.Q)
  for r = 1, 2 do
    P, Q = inc, inc
    print("both", both(fill(inc), 60, 1), both(fill(inc, dbl), 60, 1))
    print("both", both(fill(floor), 60, 0.3), both(fill(floor, ceil), 60, 0.3))
  end
end

-- t2.rw.top: a store of an inlined callee into a field that is there with no
-- value writes the slot at the top of the callee's frame; here that is a
-- temporary whose value a local of the loop still has to get
do
  local function put(o, v) local a, b, c, d, e = 1, 2, 3, v, 5; o.y = v; return a end
  local function set(o, v) o.y = v end
  local function run(o, n)
    local a, b, c = 1.5, o, o
    for i = 1, n do
      c = put(o, nil)
      set(o, b)
      if i % 13 == 0 then print("anchor", i, a, b == o, c) end
    end
  end
  for r = 1, 3 do run({x = 1, y = 2}, 40) end
end
