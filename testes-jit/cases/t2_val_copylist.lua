-- {table.unpack(t)}, made at once as a copy of the list, also with a class
local unpack = table.unpack
local function show(t) local s = {}
  for i = 1, #t + 1 do s[i] = tostring(t[i]); if i > 9 then break end end
  local keys = 0
  for _ in pairs(t) do keys = keys + 1 end
  return #t .. ":" .. keys .. ":" .. table.concat(s, ",", 1, math.min(#s, 9)) end
-- the copies of a function called 100 times with 'list' and then with 'late', too
local function try(name, copy, list, late)
  local ts = {}
  for i = 1, 6 do ts[i] = list end
  for i = 1, 100 do copy(ts, {}) end
  for k = 1, 3 do
    ts[4] = late
    local to = {}
    local ok, err = pcall(copy, ts, to)
    print(name, ok or err, #to, show(to[#to]), show(to[4] or to[1]))
    ts[4] = list; copy(ts, to)
  end
end
local list = {1, 2, 3}
local function hole() local t = {1, 2, 3, 4}; t[2] = #t > 9 or nil; return t end  -- (# is 4)
local cases = {
  float = {1.5, 2}, empty = {}, strings = {"a", "b", {} and "c"}, mixed = {1, 2.5, "x", true},
  long = (function() local t = {} for i = 1, 300 do t[i] = i end return t end)(),
  hash = {[1] = 1, [2] = 2, [3] = 3}, both = {1, 2, k = 3}, hole = hole(),
  holeindex = setmetatable(hole(), {__index = function(_, k) return -k end}),
  index = setmetatable({7, 8}, {__index = function(_, k) return -k end}),
  len = setmetatable({7, 8, 9}, {__len = function() return 2 end}),
  other = setmetatable({7, 8, 9}, {}), string = "x", none = false,
  many = (function() local t = {} for i = 1, 1000100 do t[i] = i end return t end)(),
}
local names = {}
for k in pairs(cases) do names[#names + 1] = k end
table.sort(names)
for _, k in ipairs(names) do  -- (a function of its own each)
  try(k, load("local unpack = ...; return function(ts, to) for i = 1, #ts do local c = {unpack(ts[i])}; to[i] = c end end")(unpack), list, cases[k])
end
-- in a loop, the copy changed, the source changed after it, and both looked at
local function loop(n, t)
  local s = 0
  for i = 1, n do
    local c = {unpack(t)}
    t[1] = i; c[2] = c[2] + i; c[#c + 1] = 5
    s = s + c[1] + c[2] + #c + t[2]
  end
  return s
end
print(loop(300, {1, 2, 3}), loop(300, {1.5, 2.5}), pcall(loop, 3, {1, "x"}))
-- not that: more items, fields, a range, two results wanted
local function others(n, t)
  local s = 0
  for i = 1, n do
    local a, b, c = {0, unpack(t)}, {k = i, unpack(t)}, {unpack(t, 2)}
    local d, e = unpack(t)
    local f = {(unpack(t))}
    s = s + #a + b.k + #b + #c + d + e + #f + math.max(unpack(t)) + #{[i] = i, unpack(t)}
  end
  return s
end
print(others(300, list))
-- a class for the copy, one with too many names for a layout number; then it gets metamethods
local Class = {}; Class.__index = Class
for i = 1, 20 do Class["m" .. i] = function(self) return self[1] + i end end
local function new(t) return setmetatable({unpack(t)}, Class) end
local closed = 0
local function sum(n)
  local s = 0
  for i = 1, n do local o = new(list); o[4] = i; s = s + o:m3() + #o + (o.extra or 0) end
  return s
end
print(sum(300))
Class.extra = 2; print(sum(100))
Class.__newindex = function(t, k, v) rawset(t, k, v * 2) end; print(sum(100), new(list)[4])
Class.__len = function() return 10 end; print(sum(100))
Class.__gc = function() closed = closed + 1 end; print(sum(100))
collectgarbage(); collectgarbage(); print(closed >= 100)
Class.__metatable = 1; print(sum(100), getmetatable(new(list)), pcall(setmetatable, new(list), nil))
-- a class twice, on one of two ways
local function twice(i, t)
  local c = {unpack(t)}
  if i % 2 == 0 then setmetatable(c, Class) end
  if i % 3 == 0 then c = setmetatable(c, nil and Class or getmetatable(c) and {} or {__index = {z = i}}) end
  return c.z
end
Class.__metatable = nil
for i = 1, 90 do local z = twice(i, list); if i > 84 then print(i, z) end end
-- copies kept while the collector runs
local kept = {}
for i = 1, 20000 do kept[i % 100 + 1] = {unpack(kept[i % 7 + 1] or list)} end
print(show(kept[1]), show(kept[100]))
-- a call that refuses, on a way that comes late in a function called in place
local function late(t, far)
  if far then return setmetatable(table.move(t, 1, #t, 1, {}), Class) end
  return setmetatable({unpack(t)}, Class)
end
local function user(n, from) local s = 0
  for i = 1, n do local c = late(list, i > from); s = s + c[1] + c:m1() end
  return s end
print(user(300, 300), user(300, 250), user(300, 0))
