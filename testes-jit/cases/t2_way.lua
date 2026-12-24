-- tier 2: a TEST, or a '==' with a constant of another type, of a value whose
-- type was checked goes one way without a test
local function memo (f)
  local c = {}
  return function (a, b)
    local r = c[a]
    if not r then r = {}; c[a] = r end
    local v = r[b]
    if v == nil then v = f(a, b); r[b] = v end
    return v
  end, c
end
local f, c = memo(function (a, b) return a * 100 + b end)
local s = 0
for i = 1, 3000 do
  if i % 1000 == 0 then c[i % 7] = nil end
  if i % 700 == 0 then c[i % 5][i % 11] = nil end
  if i == 2500 then c[3][4] = 0.5 end
  s = s + f(i % 7, i % 11)
end
print(s)

-- each kind of value in the slot, against each kind of constant
local kinds = {1, 2.5, 5, "x", {}, true, false, print, "n", 5.0}
local function count (l, n)
  local t, f, e, m, x, b, q = 0, 0, 0, 0, 0, 0, 0
  for i = 1, n do
    local v = l[i % #l + 1]
    if v then t = t + 1 end
    if not v then f = f + 1 end
    if v == 5 then e = e + 1 end
    if v ~= nil then m = m + 1 end
    if v == "x" then x = x + 1 end
    if v == false then b = b + 1 end
    if v == 2.5 then q = q + 1 end
  end
  return t, f, e, m, x, b, q
end
for r = 1, 3 do
  for i = 1, #kinds do print(count({kinds[i]}, 200)) end
end
print(count(kinds, 500))
print(count({1, 2, 5, 7}, 500))
print(count({1.5, 2.5, 5.0}, 500))

-- numbers and tables used before the test, so that their type is known
local function known (l, n)
  local s = 0
  for i = 1, n do
    local v = l[i]
    local w = v + 1
    if v == 5 then s = s + 1000 elseif v == nil then s = s - 1 end
    if not v then s = s + 7 else s = s + w end
    if v == 2.5 then s = s + 100 end
  end
  return s
end
local ints, flts = {}, {}
for i = 1, 100 do ints[i] = i % 9; flts[i] = i % 9 / 2 end
for i = 1, 20 do known(ints, 100); known(flts, 100) end
print(known(ints, 100), known(flts, 100))

-- while and repeat loops that go back by such a test
local function list (n)
  local l
  for i = 1, n do l = {i, next = l} end
  local s = 0
  while l ~= nil do s = s + l[1]; l = l.next end
  local n = 0
  repeat n = n + 1; local q = {n} until n > 50 or not q
  return s + n
end
for i = 1, 30 do s = s + list(i) end
print(s)

-- tables in upvalues, more than there are registers for
local a1, a2, a3, a4, a5, a6, a7, a8, a9 =
  {1}, {2}, {3}, {4}, {5}, {6}, {7}, {8}, {9}
local function many (n)
  local s, z = 0, 0
  for i = 1, n do
    s = s + a1[1] + a2[1] * i + a3[1] + a4[1] * i + a5[1] + a6[1] * i + a7[1]
    s = s + a8[1] * i + a9[1]
    if not a1 then z = z + 1 end
    if a2 == nil then z = z + 1 end
    if a9 then z = z + 2 end
    if a5 == 5 then z = z + 1 end
  end
  return s, z
end
for i = 1, 20 do many(50) end
print(many(100))
a1 = setmetatable({}, {__index = function () return 1.5 end})
print(many(100))

-- '__index' functions, whose tests are guessed when the code is made
local P = {m = function () return 3 end}
local get = {g = function (o) return o.v end}
local mt = {__index = function (o, k)
  local m = P[k]
  if m then return m end
  local g = get[k]
  if g then return g(o) end
  return nil
end}
local function use (o, n)
  local s = 0
  for i = 1, n do
    s = s + o.m() + o.g
    if o.h == nil then s = s + 1 end
    if i == 150 then P.m = nil; get.m = function () return P.old end end
    if i == 180 then P.h = 1; P.m = P.old end
  end
  P.h = nil
  return s
end
P.old = P.m
for i = 1, 10 do print(use(setmetatable({v = i}, mt), 90 + i * 10)) end
