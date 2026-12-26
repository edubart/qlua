-- fields and outer variables that each turn of a loop loads and stores: the next turn
-- need not load them (ljit_r_val.h, 'vkeep')
local A = {}; A.__index = A
function A:add(x) self.sum = self.sum + x; self.n = self.n + 1 end
local up, vp = 0, 0.5
local function sum(o, n)
  for i = 1, n do o:add(i * 0.5) end
  for i = 1, n do up = up + i end
  for i = 1, n do up = up + i; vp = vp + up % 3 * 0.5; up = up - 1 end
  local i = 0
  while i < n do i = i + 1; o.w = o.w + 1; o.w = o.w * 1.5 % 7 end
  return o.sum, o.w, up, vp
end
local function two(o, p, n)  -- may be one table
  local s = 0
  for i = 1, n do
    o.a = o.a + 1; p.a = p.a * 2 % 1000; s = s + o.a
  end
  return s, o.a, p.a
end
local function some(o, n)  -- not in all turns, and until something is found
  for i = 1, n do
    if i % 3 == 0 then o.a = o.a + i end
    o.b = o.b + o.a % 5
    if o.b > 150 then o.b = 0; return i, o.a end
  end
  return o.a, o.b
end
local function nest(o, n)
  for i = 1, n do
    for j = 1, i do o.a = o.a + j; o.c = o.b end
    o.b = o.b + o.a % 7
  end
  return o.a, o.b, o.c
end
local function list(o, n)  -- an object
  local s = 0
  for i = 1, n do s = s + o.at.v; o.at = o.at.next end
  return s
end
local function kinds(o, n, x)  -- another type
  for i = 1, n do o.a = o.a + x end
  return o.a
end
local o = setmetatable({sum = 0.0, n = 0, w = 0.5}, A)
local p, q = {a = 1, b = 2, c = 3}, {a = 5}
local a, b, c = {v = 1}, {v = 20}, {v = 300}
a.next, b.next, c.next = b, c, a
for r = 1, 30 do
  print(sum(o, r + 20))
  print(two(p, q, r + 9)); print(two(p, p, r + 9))
  print(some(p, r * 3)); print(nest(p, r % 7 + 4))
  print(list({at = a}, r + 3))
  print(kinds({a = 1}, 20, 1), kinds({a = 1}, 20, r % 9 == 8 and 0.5 or 1), kinds({a = 0.5}, 20, 1))
end
-- fields of one kind (their names have the same number modulo 50)
for k = 1, 40 do
  local t, src = {}, "local o, n = ... for i = 1, n do"
  for j = 1, 12 do
    t["f" .. k * j] = j
    src = src .. (" o.f%d = o.f%d + %d"):format(k * j, k * j, j)
  end
  local f = load(src .. " end")
  for r = 1, 3 do f(t, 30) end
  for j = 1, 12 do if t["f" .. k * j] ~= 91 * j then print("kind", k, j, t["f" .. k * j]) end end
end
