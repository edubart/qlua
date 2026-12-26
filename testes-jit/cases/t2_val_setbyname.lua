-- t[k] = v in loops where k is a string or another object in a variable: every type
-- of value, keys that are there and new ones, nil, long strings, metatables; and
-- t[k] by keys of which nothing is known when the loop is compiled.
local function put(t, keys, v, n)
  for r = 1, n do
    for i = 1, #keys do t[keys[i]] = v end
  end
  return t
end
local function sum(t, keys, n)
  local s, none = 0, 0
  for r = 1, n do
    for i = 1, #keys do
      local v = t[keys[i]]
      if v then s = s + v else none = none + 1 end
    end
  end
  return s, none
end
local function names(n, by)
  local r = {}
  for i = 1, n do r[i] = by .. i end
  return r
end
local short, long = names(40, "k"), names(9, ("long"):rep(20))
local objects = {}
for i = 1, 30 do objects[i] = i % 3 == 0 and {} or i % 3 == 1 and function () return i end or
                              coroutine.create(print) end
for _, keys in ipairs{short, long, objects} do
  local t = put({}, keys, 1, 3)
  print(sum(t, keys, 20)); put(t, keys, 2.5, 3); print(sum(t, keys, 20))
  put(t, {keys[2], keys[5]}, nil, 3); print(sum(t, keys, 20))
  put(t, keys, 3, 30); print(sum(t, keys, 20), sum({}, keys, 3))
end

-- values of other types, counted
local function count(t)
  local c = {}
  for _, v in pairs(t) do c[type(v)] = (c[type(v)] or 0) + 1 end
  local r = {}
  for k, n in pairs(c) do r[#r + 1] = k .. n end
  table.sort(r)
  return table.concat(r, " ")
end
for _, v in ipairs{"s", true, {}, print, count, false, 1 << 40} do
  local t = {}
  for r = 1, 3 do put(t, short, v, 3); print(count(t)) end
end

-- the array part must be found again after a new key moved it
local function both(t, keys, n)
  local s = 0
  for i = 1, n do
    t[i] = i
    t[keys[i % #keys + 1]] = i
    s = s + t[i]
  end
  return s, #t
end
print(both({}, short, 300)); print(both({1, 2}, short, 300)); print(both({}, objects, 300))

-- the same field by its name and by a variable
local function alias(t, k, n)
  local s = 0
  for i = 1, n do
    t.x = i; t[k] = i * 2; s = s + t.x
  end
  return s
end
print(alias({x = 1, y = 2}, "x", 100), alias({x = 1, y = 2}, "y", 100))

-- '__newindex', '__index' and a method that changes
local log = {}
local mt = {__newindex = function (t, k, v) rawset(t, k, v); log[#log + 1] = k end,
            __index = function (_, k) return #k end}
local t = put(setmetatable({}, mt), short, 7, 3)
print(#log, sum(t, short, 3), sum(t, long, 3), sum(setmetatable({}, {__index = {k3 = 4}}), short, 30))
do  -- t2.val.setvnew: keys that are there with a nil
  local function fill(t, keys)
    for i = 1, #keys do t[keys[i]] = i end
    return t
  end
  local a, b = fill({}, short), put({}, short, "s", 1)
  for r = 1, 9 do fill(a, short); fill(put(b, short, "s", 1), short) end
  log = {}
  t = put(fill({}, short), short, nil, 1)
  fill(setmetatable(t, mt), short)
  print(#log)
end
local look = load(string.dump(sum))
print(look(t, {"k1", "k2"}, 9), look(setmetatable({}, {__index = t}), {"k1", "k2"}, 30))
print(look(t, {"k1", "far", "k2", "away"}, 30), look(setmetatable({}, {__index = t}), {"k1", "far"}, 30))
local C = {}
C.__index = C
function C.a() return 1 end
function C.b() return 10 end
local function calls(o, set, n)
  local s = 0
  for i = 1, n do
    s = s + o:a() + o:b()
    if i % 50 == 0 then for _, k in ipairs(set) do C[k] = function () return i end end end
  end
  return s
end
print(calls(setmetatable({}, C), {"a", "b"}, 200))
put(C, {"a", "b"}, function () return 5 end, 40)
print(calls(setmetatable({}, C), {}, 200))

-- objects stored into an old table stay alive
local old = {}
for r = 1, 40 do
  for i = 1, #short do old[short[i]] = false end
  collectgarbage("step", 10)
  for i = 1, #short do old[short[i]] = {r + i} end
  collectgarbage("step", 100)
end
collectgarbage()
local s = 0
for i = 1, #short do s = s + old[short[i]][1] end
print(s)

-- types that change from key to key
local mixed = {a = 1, b = 2.5, c = "3", d = {4}, e = true}
local function types(t, keys, n)
  local r = {}
  for i = 1, n do r[i] = type(t[keys[i % #keys + 1]]) end
  return table.concat(r, ",", n - 5, n)
end
for _ = 1, 5 do print(types(mixed, {"a", "b", "c", "d", "e", "f"}, 100)) end
print(types(mixed, {"a", "b"}, 100), types(mixed, {"d", "f"}, 100))

-- t2.val.setvblack: an old table gets a new object, and nobody else has it.  (Only
-- some turns are compiled: tier 1 tells the collector.)
local function move(t, keys, from)
  for i = 1, #keys do t[keys[i]] = from[i]; from[i] = false end
end
collectgarbage("generational")
local to, bad = put({}, short, 0, 1), 0
for r = 1, 30 do
  put(to, short, {0}, 1); collectgarbage(); collectgarbage()
  local from = {}
  for i = 1, #short do from[i] = {i * r} end
  move(to, short, from)
  collectgarbage("step"); for i = 1, 200 do from[i] = {-1} end
  for i = 1, #short do if to[short[i]][1] ~= i * r then bad = bad + 1 end end
end
collectgarbage("incremental")
print(bad)

-- methods change in a class that a loop took for constant
local function speak(o, n)
  local s = 0
  for i = 1, n do s = s + o:a() end
  return s
end
local function class()
  local K = {z = print, a = function () return 1 end}
  K.__index = K
  return K, setmetatable({}, K)
end
move(put({}, short, {}, 1), short, put({}, short, {}, 1))
for r = 1, 4 do
  local K, o = class()
  speak(o, 200)
  local g = function () return 0 end
  move(K, {"z", "z", "z", "z", "a"}, {g, g, g, g, function () return 5 end})
  print(speak(o, 200))
end

-- the same for a library
for r = 1, 4 do
  local function lib(n)
    local s = 0
    for i = 1, n do s = s + math.abs(-i) + math.max(i, 3) end
    return s
  end
  local abs, max, g = math.abs, math.max, function () return 0 end
  math.z = g
  print(lib(100))
  move(math, {"z", "z", "z", "abs", "max"}, {g, g, g, max, abs})
  print(lib(100))
  math.abs, math.max, math.z = abs, max, nil
end

-- t2.val.setvworld: a key that was not there a moment ago
local function counts(keys, n)
  local seen, new = {}, 0
  for i = 1, n do
    local k = keys[i % #keys + 1]
    seen[k] = (seen[k] or 0) + 1
    if seen[k] == 1 then new = new + 1 end
  end
  return new, seen[keys[1]]
end
for _ = 1, 3 do print(counts(short, 200)); print(counts(objects, 200)) end
-- a method that a loop calls is replaced by a key in a variable
do
  local C = {}
  C.__index = C
  function C.get(o, i) return i end
  C.other = C.get
  local function set(t, keys, v, n)
    for r = 1, n do
      for i = 1, #keys do t[keys[i]] = v end
    end
  end
  local names, both = {"other", "more"}, {"other", "get"}
  local function run(o, n)
    local s = 0
    for i = 1, n do
      s = s + o:get(i)
      if i % 10 == 0 then
        set(C, i % 20 == 0 and both or names, function (o, k) return k + i end, 3)
      end
    end
    return s
  end
  for r = 1, 5 do print("a method by a key", run(setmetatable({}, C), 100)) end
end
