-- tier 2: functions of libraries, methods and places of fields that a loop with others inside looks
-- up in every turn are checked on the edges into it ('given'; points
-- t2.given.check, t2.upv.what)
local floor, ceil = math.floor, math.ceil

-- changed between two entries, and in the loop: by a store, a call, a callee
local SRC = [[
local M, other = ...
local function leaf (x) return M.f(x) * 2 end
local function run (n, how)
  local s = 0
  for i = 1, n do
    s = s + M.f(i + 0.5)
    for j = 1, 2 do s = s + j end
    s = s + leaf(i + 0.25) + M.g(i + 0.75)
    if i == how then M.f = other
    elseif i == how - 100 then rawset(M, "f", other)
    elseif i == how - 200 then M = {f = other, g = other, x = 1}
    end
  end
  return s
end
return run]]
local function mine (x) return x * 4 end
for _, other in ipairs{ceil, mine, 7, {}} do
  for _, how in ipairs{0, 1, 5, 9, 10, 101, 105, 110, 201, 205, 210} do
    local M = {f = floor, g = ceil, x = 1}
    local env = {M = M, rawset = rawset, x = 1}
    local run = load(SRC:gsub("local M, other = ...", "local other = ..."), "=s", "t", env)(other)
    for _ = 1, 3 do run(10, 0) end
    print(how, pcall(run, 10, how))
    print(how, pcall(run, 10, 0))
    env.M = {x = 1, g = ceil, f = floor}
    print(how, pcall(run, 10, 0))
  end
end

-- the callee is another closure of the same function, with other globals
local A, B = {M = {f = floor, x = 1}, x = 1}, {M = {f = ceil, x = 1}, x = 1}
local make = load([[
local e = ...; local _ENV = e
local function leaf (x) return M.f(x) end
return leaf, function (g, n)
  local s = 0
  for i = 1, n do s = s * 2 + M.f(i + 0.5) + g(i + 0.5) end
  return s
end, function (v) _ENV = v end]])
local a, run, set = make(A)
for _ = 1, 4 do print(run(a, 9)) end
local b, run2, set2 = make(B)
for _ = 1, 4 do print(run(b, 9), run(a, 9), run2(a, 9), run2(b, 9)) end
set(B); print(run(a, 9), run(b, 9)); set(A)
debug.upvaluejoin(a, 1, b, 1); print(run(a, 9), run2(a, 9))
print(run(b, 9))

-- methods: of an object in a local variable, an upvalue, or either; another
-- object, class or method between two entries, in a turn, or in an inner loop
local function class (k)
  local C = {k = k, x = 1}
  C.__index = C
  function C:get (x) return self.v * C.k + x end
  function C:other (x) return self.v - x end
  return C
end
local OBJ = [[
local up, new, C, D = ...
local function get2 (self, x) return self.v * 100 + x end
local function set (o) up = o end
local function change (how, o)
  if how == 1 then up = new
  elseif how == 2 then set(new)
  elseif how == 3 then setmetatable(o, D)
  elseif how == 4 then C.get = get2
  elseif how == 5 then rawset(C, "get", get2)
  elseif how == 6 then o.get = get2
  elseif how == 7 then C.__index = D
  elseif how == 8 then setmetatable(o, nil)
  end
end
return set, change, function (o, n, at, how, list)
  local s = 0
  LOOP
    s = s % 1000003 + up:get(i)
    for j = 1, 2 do
      s = s + j
      if i == at and j == 2 then
        if how == 9 then up = new elseif how == 10 then o = new
        elseif how == 11 then o.get = get2 elseif how == 12 then C.get = get2
        else change(how, how % 2 == 0 and o or up) end
      end
    end
    s = s + o:get(i) + (i % 3 == 0 and o or up):get(i) + up:other(i)
  end
  return s
end]]
for _, loop in ipairs{"for i = 1, n do", "for i, x in ipairs(list) do s = s + x",
                      "for i, x in next, list do s = s + x",
                      "local i = 0; while i < n do i = i + 1"} do
  local src = OBJ:gsub("LOOP", loop)
  local list = {1, 2, 3, 4, 5, 6, 7, 8, 9}
  for how = 0, 12 do
    for at = 1, 9, 4 do
      local C, D = class(3), class(7)
      local function obj (v, c) return setmetatable({v = v, x = 1}, c) end
      local set, change, run = load(src, "=o")(obj(1, C), obj(5, D), C, D)
      local r = {}
      for _ = 1, 3 do r[#r + 1] = run(obj(2, C), 9, 0, 0, list) end
      r[#r + 1] = tostring(select(2, pcall(run, obj(3, C), 9, at, how, list)))
      r[#r + 1] = tostring(select(2, pcall(run, obj(2, C), 9, 0, 0, list)))
      set(obj(4, D)); r[#r + 1] = tostring(select(2, pcall(run, obj(2, C), 9, 0, 0, list)))
      r[#r + 1] = tostring(select(2, pcall(run, obj(2, D), 9, 0, 0, list)))
      print(how, at, table.concat(r, " "))
    end
  end
end

-- what is found out about a value that an upvalue had says nothing about its next
do
  local C, D = class(3), class(7)
  D.other = function (self, x) return self.v * 50 + x end
  local up
  local function run (a, b, n, at)
    local s = 0
    up = a
    for i = 1, n do
      local o = up
      s = s + o:get(i)
      if i == at then up = b end
      s = s * 2 % 1000003 + o:other(i) + up:other(i)
      up = a
      for j = 1, 2 do s = s + j end
    end
    return s
  end
  local a, b, c = setmetatable({v = 1, x = 1}, C), setmetatable({v = 2, x = 1}, C), setmetatable({v = 2, x = 1}, D)
  for _ = 1, 3 do run(a, b, 20, 7) end
  for at = 1, 20, 3 do print(at, run(a, c, 20, at)) end
end

-- another function or class at an entry, after the loop is compiled for the first
do
  local env = {M = {f = floor, x = 1}, x = 1}
  local lib = load([[return function (o, n)
    local s = 0
    for i = 1, n do
      s = s + M.f(i + 0.5)
      for j = 1, 2 do s = s + j end
    end
    return s
  end]], "=lib", "t", env)()
  local function get (o, n)
    local s = 0
    for i = 1, n do
      s = s + o:get(i)
      for j = 1, 2 do s = s + j end
    end
    return s
  end
  local a, b = setmetatable({v = 1, x = 1}, class(3)), setmetatable({v = 2, x = 1}, class(7))
  for _ = 1, 40 do lib(a, 40); get(a, 40) end
  env.M.f = ceil
  print(lib(a, 40), get(b, 40), get(a, 40))
end

-- fields: another layout or type between two entries, in a turn or an inner loop
do
  local function run (o, p, n, at, how)
    local s = 0
    for i = 1, n do
      s = s + o.a * 2 + o.b + p.a + p.c
      for j = 1, 2 do
        s = s + j
        if i == at and j == 1 then
          if how == 1 then o.a = 0.5 elseif how == 2 then o.b = 7.25
          elseif how == 3 then for k = 1, 9 do o["n" .. k] = k end
          elseif how == 4 then rawset(p, "c", "3")
          elseif how == 5 then o.a, o.z, o.a = nil, 1, 9
          elseif how == 6 then o = {b = 5, a = 6, e = 1, f = 2, g = 3}
          elseif how == 7 then o = p elseif how == 8 then p.a = nil end
        end
      end
      s = s + o.a - p.c * 3
    end
    return s
  end
  local function objs ()
    return {a = 1, b = 2, c = 3}, {c = 1.5, a = 2.5, b = 1, d = 8}
  end
  local o, p = objs()
  for _ = 1, 40 do run(o, p, 40, 0, 0) end
  for how = 0, 8 do
    o, p = objs()
    print(how, pcall(run, o, p, 40, 11, how))
    print(how, pcall(run, o, p, 40, 0, 0))
    o, p = objs()
    print(how, pcall(run, p, o, 40, 0, 0))
    print(how, pcall(run, o, p, 40, 0, 0))
  end
  print(pcall(run, "x", p, 40, 0, 0))
  print(pcall(run, o, nil, 40, 0, 0))
  print(run({a = 1, b = 2, c = 3, x = 1}, {a = 1, b = 2, c = 3}, 40, 0, 0))
  local function sum (o, p, n)
    local s = 0
    for i = 1, n do
      s = s + o.a * 2 + o.b
      for j = 1, 2 do s = s + j end
      s = s - p.a * 3 + p.b
    end
    return s
  end
  o, p = {a = 1, b = 2}, {a = 1.5, b = 2}
  for _ = 1, 40 do sum(o, p, 40) end
  print(sum({b = 7, a = 1}, p, 40), sum({a = 1, b = 7}, p, 40), sum(o, {b = 4.5, a = 1.5}, 40))
  print(sum({x = 1, a = 3, b = 7}, p, 40), sum({a = 1.5, b = 2}, p, 40), sum(o, o, 40))
  print(sum(o, {a = "2", b = "7"}, 40), pcall(sum, o, {b = 2}, 40), pcall(sum, o, "p", 40))
end
