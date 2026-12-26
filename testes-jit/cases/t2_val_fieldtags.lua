-- Types of fields that are kept over stores which change the types of others, in the value
-- compiler ("vnumtag"); the guess whether a loop appends to an array ("vappends").
-- mutate: t2.val.numtag
local function run(o, p, n, w)
  local s = 0.0
  for i = 1, n do
    s = s + o.x * o.y
    p.a = p.a + (i % 7 == 0 and 0.5 or 1)
    if w and i > n - 3 then p.x = i % 2 == 0 and i or i + 0.5 end
    p.b = i % 3 == 0 and i or i / 2
    s = s + o.y + p.b
    if i % 50 == 0 then p.a = 1 end
  end
  return s, o.x, math.type(o.x), p.a, p.b
end
local o, p = {x = 1.5, y = 2.5}, {a = 1, b = 0, x = 1}
print(run(o, p, 300)) print(run(o, p, 300, true)) print(run(p, p, 0))
local q = {a = 1, b = 0, x = 2.5, y = 0.5}
print(run(q, q, 100)) print(run(q, q, 100, true)) print(run(q, q, 100, true)) print(run(q, q, 100))
local function inner(o, p, n) local s = 0
  for i = 1, n do
    for j = 1, 4 do p.a = j % 2 == 0 and j or j / 4 s = s + p.a end
    for j = 1, 4 do s = s + o.a * 2 end
  end return s, math.type(o.a) end
local z = {a = 3, b = 1}
print(inner(z, {a = 1, b = 1}, 50)) print(inner(z, z, 50)) z.a = 1.5 print(inner(z, z, 50))
local function byname(o, p, n, k) local s = 0
  for i = 1, n do p.a = i % 2 == 0 and i or i / 4 s = s + o[k] end return s, math.type(o[k]) end
for _, k in ipairs{"a", "b"} do print(byname(z, z, 90, k)) print(byname(z, {a = 1}, 90, k)) end

local function fill(t, n, from, step) for i = from, n, step do t[i] = i % 5 == 0 and i or i * 0.5 end return #t end
local function sum(t) local s = 0 for i = 1, #t do s = s + t[i] end return s, math.type(s) end
local a = {} print(fill(a, 300, 1, 1), sum(a)) print(fill(a, 300, 1, 1), sum(a)) print(fill(a, 700, 1, 1), sum(a))
print(fill(a, 1, 700, -1), sum(a)) print(fill({}, 300, 2, 2) >= 0)
local mt = setmetatable({0}, {__newindex = function(t, k, v) rawset(t, k, v + 1) end})
print(fill(mt, 200, 1, 1), sum(mt)) print(fill(mt, 300, 1, 1), sum(mt))
local function two(n, k) local l, r = {}, {} for i = 1, n do l[i] = i * 0.5 r[i + k] = l[i] + 1 end return sum(l), #r, r[n + k] end
print(two(400, 0)) print(two(400, 1) > 0)
local function shift(t, n) for i = 1, n do t[i] = t[i + 1] t[i + n] = i end return #t end
print(shift({1, 2, 3}, 200) > 0)
local function str(n) local t = {} for i = 1, n do t[i] = i % 2 == 0 and "a" or i end return #t, t[n], t[n - 1] end
print(str(301))
