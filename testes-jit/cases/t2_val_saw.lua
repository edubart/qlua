-- The value compiler goes by the types that tier 1 saw calls and reads give ("t1_saw"):
-- several of one place, where the value at hand at compile time shows one of them only
-- (LUA_JIT_THRESHOLD=0 makes the first version at once: 3 and up show it)
local none = {}
local function item(i) if i % 3 == 0 then return nil elseif i % 3 == 1 then return {v = i} end return {v = 1, w = i} end
local function num(i) if i % 2 == 0 then return i end return i / 2 end
local function any(i) if i % 4 == 0 then return "4" elseif i % 4 == 1 then return i elseif i % 4 == 2 then return none end return i / 2 end
local function two(i) return i, i % 2 == 0 and "a" or nil end
local function run(n, t, from)
  local s, c, z = 0, 0, 0
  for i = from or 1, n do
    local a, b, d = item(i), num(i), any(i)
    if a then s = s + a.v end
    c = c + b
    if d == "4" then z = z + 1 elseif d ~= none then z = z + d * 2 end
    local e, f = t[i], t.x
    if e then s = s + e.v end
    if f then c = c + #f end
    local g, h = two(i)
    if h then s = s + g end
    t.x = (i % 5 == 0) and "abc" or nil
  end
  return s, c, math.type(c), z
end
local t = {} for i = 1, 100, 1 do t[i] = i % 7 ~= 0 and {v = i} or false end
print(run(100, t)) print(run(100, t)) print(run(150, t, 50)) print(run(3, t))
for i = 1, 100 do t[i] = {v = i / 2} end
print(run(100, t)) t[50] = nil print(run(100, t))
-- a call that never returned in tier 1, and one that gives a function of either kind
local function f(i) return i % 2 == 0 and math.floor or num end
local function g(n) local s = 0 for i = 1, n do s = s + f(i)(i + 0.5) end return s end
print(g(100), g(101))
-- the same slot after two ways, and what an inlined function gives on
local function h(i) local x if i % 2 == 0 then x = num(i) else x = item(i) end return x end
local function k(n) local s = 0 for i = 1, n do local x = h(i) s = s + (type(x) == "table" and x.v or x or 0) end return s end
print(k(100), k(7), k(200))
