-- Regions: a method of the object's class or of a parent class is found in two
-- steps: the object lacks the name and has the metatable seen when compiling
-- (each object), and this metatable leads to the method (once: a fact).
local M = dofile((arg[0]:match(".*/") or "") .. "_mm.lua")
local hot = M.hot

local function class (base, c)
  c = c or {}
  c.__index = c
  return setmetatable(c, base and {__index = base})
end
local Base = class()
function Base:val () return self.v end
function Base:add (n) return self.v + n end
local Mid = class(Base)
function Mid:mid () return self.v * 2 end
local Leaf = class(Mid)
function Leaf:own () return self.v * 3 end
local function new (c, v, extra)
  local o = {v = v, w = 0}
  if extra then o[extra] = function (self) return self.v + 5000 end end
  return setmetatable(o, c)
end

-- many objects of one class; then one at place 'at' is something else
local function sum (l)
  local s = 0
  for i = 1, #l do
    local o = l[i]
    s = s + o:val() + o:mid() + o:own()
    s = s + o:add(i)
  end
  return s
end
local function list (n, at, x)
  local l = {}
  for i = 1, n do l[i] = new(Leaf, i % 9) end
  if at then l[at] = x end
  return l
end
local good = list(40)
local Other = class(Mid)
function Other:own () return self.v * 7 end
function Other:val () return -self.v end
local Fn = setmetatable({}, {__index = Leaf})
Fn.__index = function (t, k) return Leaf[k] end
local odd = {
  {"class", new(Other, 3)}, {"own val", new(Leaf, 3, "val")},
  {"own mid", new(Leaf, 3, "mid")}, {"own own", new(Leaf, 3, "own")},
  {"no metatable", {v = 1}}, {"parent", new(Mid, 4)}, {"string", "abc"},
  {"number", 12}, {"function", new(Fn, 5)}, {"empty", new({}, 5)},
}
for _, x in ipairs(odd) do
  for _, at in ipairs {1, 2, 20, 40} do
    for i = 1, 30 do sum(good) end
    local l = list(40, at, x[2])
    hot(x[1] .. at, function (i) return select(2, pcall(sum, i < 5 and good or l)) end, 12)
  end
end

-- the chain changes inside of the loop: by a store in Lua, by one with a name
-- that is not known, or in C; and back
local f1, f2 = Base.add, function (self, n) return self.v + n * 1000 end
local function chg (l, at, how, c, k, v, w)
  local s = 0
  for i = 1, #l do
    local o = l[i]
    s = s + o:add(1)
    if i == at then
      if how == 1 then c.add = v
      elseif how == 2 then c[k] = v
      elseif how == 3 then rawset(c, k, v)
      elseif how == 4 then c.__index = v
      elseif how == 5 then setmetatable(c, v)
      elseif how == 6 then getmetatable(c).__index = v
      else o.w = o.w + 1; o.name = "x" end
    end
    s = s + o:add(1) * 3
    if i == at + 4 then
      if how == 1 then c.add = w
      elseif how == 2 then c[k] = w
      elseif how == 3 then rawset(c, k, w)
      elseif how == 4 then c.__index = w
      elseif how == 5 then setmetatable(c, w)
      elseif how == 6 then getmetatable(c).__index = w end
    end
    s = (s + o:add(1) * 7) % 1000003
  end
  return s
end
local Alt = {add = f2, val = Base.val, mid = Mid.mid, own = Leaf.own}
local mtL, mtM = getmetatable(Leaf), getmetatable(Mid)
local how = {
  {1, Base, "add", f2, f1}, {1, Leaf, "add", f2, nil}, {1, Mid, "add", f2, nil},
  {2, Base, "add", f2, f1}, {2, Leaf, "add", f2, nil}, {3, Mid, "add", f2, nil},
  {3, Base, "add", f2, f1}, {4, Leaf, "", Alt, Leaf}, {5, Leaf, "", {__index = Alt}, mtL},
  {5, Mid, "", {__index = Alt}, mtM}, {6, Leaf, "", Alt, Mid}, {6, Mid, "", Alt, Base},
  {7}, {4, Leaf, "", function (t, k) return Alt[k] end, Leaf}, {4, Leaf, "", nil, Leaf},
  {6, Mid, "", nil, Base}, {1, Mid, "add", 12, nil}, {5, Mid, "", nil, mtM},
}
for n, h in ipairs(how) do
  for i = 1, 6 do chg(list(40), 100, table.unpack(h, 1, 5)) end
  hot("change" .. n, function (i)
    local r = {pcall(chg, list(40), i < 5 and 100 or i % 33 + 1, table.unpack(h, 1, 5))}
    Base.add = f1; Leaf.add = nil; Mid.add = nil
    Leaf.__index = Leaf; mtL.__index = Mid; mtM.__index = Base
    setmetatable(Leaf, mtL); setmetatable(Mid, mtM)
    return r[2]
  end, 14)
end

-- between two runs: tables of the chain with other sizes and orders of names
local function run (l, n) local s = 0 for i = 1, n do s = s + l[i]:own() + l[i]:add(i) end return s end
for i = 1, 60 do run(good, 40) end
for k = 1, 40 do
  Leaf["x" .. k] = k; Base["y" .. k * 3] = k
  if k % 7 == 0 then Leaf.own, Leaf.zz = nil, 1; Leaf.own = function (s) return s.v * k end end
  hot("size" .. k, function () return run(good, 40) end, 6)
end
for k = 1, 12 do  -- '__index' in a metatable that grows, under other names
  local mt = {__index = Leaf}
  for j = 1, k do mt["n" .. j] = Alt end
  if k % 3 == 0 then mt.__index = Alt elseif k % 3 == 1 then mt.__index = f1 end
  local l = {} for i = 1, 40 do l[i] = setmetatable({v = i, w = 1}, mt) end
  hot("mt" .. k, function () return select(2, pcall(run, l, 40)) end, 20)
end

-- a class that a collection empties, and a finalizer that changes one
do
  local Weak = setmetatable({}, {__mode = "v"})
  local up = {}
  local keep = function (s, n) return s.v + n + #up end
  Weak.__index = Leaf; Weak.add = keep
  local o = setmetatable({v = 1, w = 2}, setmetatable({__index = Weak}, nil))
  local function loop (o, n) local s = 0 for i = 1, n do s = s + o:add(1) Made = {s} end return s end
  for i = 1, 60 do loop(o, 50) end
  keep = nil
  print(pcall(loop, o, 0)); collectgarbage()
  print(pcall(loop, o, 50))
  local hit = 0
  Weak = nil
  local C = class(); function C:add (n) return self.v + n end
  o = setmetatable({v = 1, w = 2}, C)
  for i = 1, 60 do loop(o, 50) end
  setmetatable({}, {__gc = function () C.add = function (s, n) hit = hit + 1 return s.v + n end end})
  loop(o, 200000)
  print(hit > 0)
end

-- one change in the last run of a loop, each time with new functions, which have not
-- learned that it can happen; called through C, which stays in the region
local function fresh (name)
  local code = [[local function m (s) return s.v + 1 end
    local function nop () end
    local function run (l, f)
      local s, fs = 0, {}
      for i = 1, #l do fs[i] = i == 20 and f or nop end
      for i = 1, #l do
        pcall(fs[i])
        s = s + l[i]:m()
      end
      return s
    end
    return run, m, function (s) return s.v * 100 end]]
  return load((code:gsub(":m", ":" .. (name or "m"))))()
end
local function once (name, depth, change)
  local run, m, other = fresh()
  local C = {m = m}                 -- (a node for each: names can take it over)
  local mt, top = {__index = C}, C
  for d = 2, depth do top = setmetatable({n = d}, {__index = top}) end
  mt.__index = top
  local l = {}
  for i = 1, 40 do l[i] = setmetatable({v = i, w = 1}, mt) end
  for i = 1, 120 do run(l) end
  print(name, depth, pcall(run, l, function () change(C, mt, m, other, top) end))
end
for depth = 1, 3 do
  once("method", depth, function (C, mt, m, o) C.m = o end)
  once("no method", depth, function (C) C.m = nil end)
  once("other name", depth, function (C, mt, m) C.m = nil; C.k = m end)
  once("number", depth, function (C) C.m = 1 end)
  once("no index", depth, function (C, mt) mt.__index = nil end)
  once("other event", depth, function (C, mt, m, o, top) mt.__index = nil; mt.index = top end)
  once("function", depth, function (C, mt, m, o) mt.__index = function () return o end end)
  once("other table", depth, function (C, mt, m, o) mt.__index = {m = o} end)
  once("shadow", depth, function (C, mt, m, o, top) top.m = o end)
end
local weak = {__mode = "v"}
once("collected", 1, function (C, mt, m)  -- (the value goes, the node stays)
  C.m = nil; setmetatable(C, weak)
  C.m = load"return function () return 1 end"(); collectgarbage()
end)
for depth = 2, 3 do
  once("no parent", depth, function (C, mt, m, o, top) setmetatable(top, nil) end)
  once("parent without index", depth, function (C, mt, m, o, top) getmetatable(top).__index = nil end)
  once("parent's function", depth, function (C, mt, m, o, top)
    getmetatable(top).__index = function () return o end end)
end

-- stores that the loop makes in every turn, now and then of something else;
-- one by another name changes nothing
for how, store in ipairs {
  "C.m = v", "C[name] = v", "rawset(C, name, v)", "mt.__index = ts[i]",
  "mt[index] = ts[i]", "C.x = v", "C.x = v; mt.z = i", "l[i].m = i % 9 == 8 and v or nil",
} do
  for depth = 1, 2 do
    local run, m, other = load([[local function m (s) return s.v + 1 end
      local function run (l, C, mt, name, index, fs, ts)
        local s = 0
        for i = 1, #l do
          s = s + l[i]:m() * 3
          local v = fs[i]
          ]] .. store .. [[;
          s = s + l[i]:m()
        end
        return s
      end
      return run, m, function (s) return s.v * 100 end]])()
    local C = {m = m, x = m}
    local mt = {__index = C, z = 1}
    if depth == 2 then mt.__index = setmetatable({q = 1}, {__index = C}); mt = getmetatable(mt.__index) end
    local D = {m = other, x = 1}
    local l, same, fs, st, ts = {}, {}, {}, {}, {}
    local class = depth == 1 and mt or {__index = setmetatable({q = 1}, mt)}
    for i = 1, 40 do
      l[i] = setmetatable({v = i, w = 1}, class); same[i] = m; fs[i] = i % 17 == 9 and other or m
      st[i] = C; ts[i] = i % 17 == 9 and D or C
    end
    for i = 1, 120 do run(l, C, mt, "m", "__index", same, st) end
    print("store", how, depth, run(l, C, mt, "m", "__index", fs, ts))
  end
end

-- a table of the chain gets smaller, and where the name was, others have it
-- (other names lie at other places)
for k = 1, 48 do
  for which = 1, 2 do
    local run, m, other = fresh("m" .. k)
    local C, mt, l, spray = {}, {}, {}, {}
    local t, name, x = C, "m" .. k, m
    if which == 2 then C[name] = m; t, name, x = mt, "__index", C else mt.__index = C end
    for i = 1, 31 do t["f" .. i * k] = i end
    t[name] = x
    for i = 1, 40 do l[i] = setmetatable({v = i, w = 1}, mt) end
    for i = 1, 120 do run(l) end
    for i = 1, 400 do spray[i] = {} end  -- (their nodes side by side)
    for i = 1, 400 do spray[i][name] = x; spray[i].z = 1 end
    print("smaller", k, which, pcall(run, l, function ()
      for i = 1, 31 do t["f" .. i * k] = nil end
      t[name] = nil
      for i = 200, 230, 5 do spray[i] = nil end
      collectgarbage()
      t.g = 1  -- (a name that falls on its node makes the table smaller)
      for i = 1, 200 do t["g" .. i] = i; t["g" .. i] = nil end
    end))
  end
end

-- the method is collected, and another function gets its address and its name
for k = 1, 40 do
  local function maker (e)
    return load("local u = ...; return function () return function (s) return " .. e .. ", u end end")(1)
  end
  local run = fresh()
  local fa, fb = maker "s.v + 1", maker "s.v * 1000"
  local C, l = {m = fa()}, {}
  local mt, top = {}, C
  for d = 1, k % 3 do top = setmetatable({n = d}, {__index = top}) end
  mt.__index = top
  for i = 1, 40 do l[i] = setmetatable({v = i, w = 1}, mt) end
  for i = 1, 120 do run(l) end
  local at, keep = string.format("%p", C.m), {}
  C.m = nil; collectgarbage()
  for t = 1, 300 do
    keep[t] = fb()
    if string.format("%p", keep[t]) == at then C.m = keep[t]; break end
  end
  C.m = C.m or keep[1]
  print("address", k, run(l))
end
