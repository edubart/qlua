-- Loops over 'ipairs' that change types of items, and what else a region with
-- stores of any type must not forget.

-- the items after the current one, and the end, are what the loop makes of them
local function shift (t, d) for i, v in ipairs(t) do t[i] = v + d end end
local function retype (t, x) for i, v in ipairs(t) do t[i + 1] = x end return #t end
local function stop (t, u) for i, v in ipairs(t) do u[4] = nil end return u end
local function longer (t)
  local n = 0
  for i, v in ipairs(t) do n = n + v if i < 6 then t[i + 1] = i end end
  return n
end
local function count (t) local n = 0 for _, v in ipairs(t) do n = n + 1 end return n end
for k = 1, 20 do
  local t = {1, 2, 3, 4}
  shift(t, 1); shift(t, 0.5)
  io.write(table.concat(t, " "), "|")
  t = {1, 2.5, 3, 4}
  shift(t, 1)
  io.write(table.concat(t, " "), "|")
  t = {1, 2, 3, 4, 5, 6, 7, 8}
  stop({3, 2, 1}, t)
  io.write(count(t), " ", longer({1, 2, nil, nil, nil, nil, nil}), "\n")
end
do
  local t = {}
  for i = 1, 50 do t[i] = i end
  local function cut (t, k) local n = 0 for i, v in ipairs(t) do n = n + v if i == k then t[k + 1] = nil end end return n end
  for i = 48, 8, -1 do io.write(cut(t, i), " ") end
  print(cut(t, 3))
  -- it ends, or goes on, behind the items that were counted before it
  local function more (t, x) for i, v in ipairs(t) do if i == #t and i < 30 then t[i + 1] = x end end return #t end
  for i = 1, 20 do io.write(more({1, 2, i}, 7), " ", more({1, 2, i}, 0.5), " ") end
  print()
  local function push (t) local n = 0 for i, v in ipairs(t) do n = n + v if i < 9 then t[#t + 1] = i end end return n end
  for i = 1, 20 do io.write(push({1, 2, i}), " ", push({1}), " ") end
  print()
  local function first (t) local n = 0 for i, v in ipairs(t) do t[i] = 0.5 n = n + v end return n end
  for i = 1, 20 do io.write(first({1, 2, i}), " ", first({1}), " ") end
  print()
end

do  -- a variable that a function has: after a return, too
  local get
  local function capt (m, c)
    local p = 0
    get = function () return p end
    for i = 1, m do p = i if i == c then return end end
  end
  local bad = 0
  for i = 1, 60 do capt(20, i % 19 + 1) if get() ~= i % 19 + 1 then bad = bad + 1 end end
  print(bad)
end

do  -- no exit between a new item and its value
  local n, r = 0, {}
  local function two (k, m) for i = k, m do r[#r + 1] = i; r[#r + 1] = n end end
  for k = 1, 3 do two(1, 20) end
  n = 0.5
  two(1, 20)
  print(#r, r[121], r[122], r[123], r[160])
end

do  -- math.max with one argument
  local function one (x) local s = 0.0 for i = 1, 20 do s = s + math.max(x) + i * 1.5 end return s end
  print(one(0.25), one(0.5), one(0.75))
end

do  -- a table that is not made is no other one, but '__eq' decides
  local mt = {__eq = function () return true end}
  local function same (t) local n = 0 for i = 1, 20 do local o = {x = i} if o == t then n = n + o.x end end return n end
  for i = 1, 3 do io.write(same({}), " ") end
  print(same(setmetatable({}, mt)))
end

-- objects in functions that are inlined, and in their open arguments
do
  local function len (o) return o.x * o.x + o.y * o.y end
  local function move (o, d) o.x = o.x + d; return o end
  local function va (...) local a, b = ... return a.x + b.x + select("#", ...) end
  local function va2 (...) local a, b = ... return a.x + b.x end
  local function make (a, b) return {x = a, y = b} end
  local keep
  local function run (n, at)
    local s, p = 0, make(0, 1)
    for i = 1, n do
      local q = make(i, s & 7)
      s = s + len(q) + va2(q, move(p, 1))
      if i == at then keep = p end
      if i % 16 == 0 then p = make(p.x, i) end
    end
    return s, p.x, p.y
  end
  for i = 1, 5 do print(run(40, i * 9)) print(keep.x, keep.y) end
end

do  -- an object that gets a new key in a loop, of which the first turn comes apart
  local function late (n)
    local a, c = {x = 1, y = 2.5}, {x = 1, y = 2.5}
    local b = a
    for i = 1, n do
      for j = 3, 1, -1 do a = {x = i + a.y * 0.5, y = c.y * j} end
      b = {x = b.x - a.x, y = i}
      c.late = b.x
    end
    return a.x, a.y, b.x, b.y, c.late
  end
  for i = 1, 100 do late(i & 7) end
  print(late(7))
end
