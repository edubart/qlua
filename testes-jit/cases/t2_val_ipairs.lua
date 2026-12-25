-- Loops over 'ipairs' as counted loops: the items of one type are counted before.
local function sum (t)
  local s = 0
  for i, x in ipairs(t) do s = s + x * i end
  return s
end
local function floats (t)  -- (another type of 's' after the first turn)
  local s = 0
  for _, x in ipairs(t) do s = s * 0.5 + x end
  return s
end
local function only (t)
  local n = 0
  for i in ipairs(t) do n = n + i end
  return n
end
local function nested (t, n)
  local s = 0
  for k = 1, n do
    for _, r in ipairs(t) do
      for i, x in ipairs(r) do s = s * 0.5 + x * i end
    end
  end
  return s
end
local function find (t, k)
  for i, x in ipairs(t) do if x == k then return i end end
  return -1
end
local function brk (t, k)
  local r = 0
  for i, x in ipairs(t) do
    if x == k then break end
    r = i
  end
  return r
end
local function store (t)
  for i, x in ipairs(t) do t[i] = x + 1 end
  return t[1] + t[#t]
end
local function long (t, f)  -- (compiled within the loop; 'f' may change it)
  local s = 0
  for i, x in ipairs(t) do
    if i == 40 then f(t) end
    s = s + x * i
  end
  return s
end
local function mid (t)  -- (only ever compiled within the loop)
  local s = 0
  for i, x in ipairs(t) do s = s + x * i end
  return s
end
local function fill (n, d) local t = {}; for i = 1, n do t[i] = i + d end return t end
local function nop () end
local I, F = fill(50, 0), fill(50, 0.5)
local T = {fill(3, 0), fill(1, 0), {}, fill(20, 0)}
local last = {}
local function show (...)
  local s = table.concat({...}, " ")
  if s ~= last[1] then last[1] = s; print(s) end
end
for k = 1, 60 do
  show(sum(I), sum{}, sum{7}, floats(F), floats{}, floats{2}, only(I), only{})
  show(nested(T, 3), find(I, 40), find(I, 99), brk(I, 30), brk(I, 99), store(F) - 2 * k)
  show(long(I, nop), nested({{1}}, k % 4))
end
-- other lengths, and what ends the count of items early
for n = 0, 20 do io.write(sum(fill(n, 0)), " ") end
print()
local function ended (t) print(sum(t), floats(t), only(t), brk(t, 99)) end
ended{1, 2, 3, 4.5, 5}                    -- another type
ended{1, 2, 3, "4", 5}
ended{1, 2, nil, 4}
ended{1, 2, 3, 4, [5] = 5, [6] = 6}       -- more in the hash part
ended{[1] = 1, [2] = 2}
local more = {__index = function (_, i) if i < 9 then return i end end}
ended(setmetatable({1, 2, 3}, more))      -- more by '__index'
ended(setmetatable({1, nil, 3}, more))
ended(setmetatable({1, 2, 3}, {}))
print(mid(fill(9000, 0)))
-- items that are no numbers
local function any (t, k)
  local n, last = 0, k
  for i, x in ipairs(t) do
    if x == k then n = n + i else last = x end
  end
  return n, last
end
local function truth (t)
  local n = 0
  for i, x in ipairs(t) do if x then n = n + i else n = n - 1 end end
  return n
end
local L = ("x"):rep(60)
for k = 1, 60 do
  show(any({"a", "b", "a", "c", "a", "a", "b", "a", "b", L, "a"}, "a"))
  show(tostring(select(2, any({true, false, true, true, k > 40}, true))))
  show(any({nop, print, nop, print, nop}, nop) + any({print, print, any, print}, any))
  show(truth{true, false, true, true, false, false, true, k % 2 == 0, true, true})
end
print(any({"a", "b", 1, "a"}, "a")); print(any({"a", nil, "a"}, "a"))
print(truth{true, 1, false}, truth{false}, truth{})
-- the loop entered at an item that is not in the array part, or not there at all
local t = fill(8, 0)
t = {1, 2, 3, 4, table.unpack({5, 6, 7, 8}, 1, 0)}
for i = 60, 5, -1 do t[i] = i end
print(long(t, nop), sum(t))
print(mid(t))
t = setmetatable(fill(600, 0), {__index = function (_, i) if i < 600 then return -i end end})
for i = 3, 599 do t[i] = nil end
print(mid(t), sum(t))
print(long(fill(60, 0), function (t) t[41] = nil end))
print(long(fill(60, 0), function (t) t[45] = 0.5 end))
print(long(fill(60, 0), function (t) t[61] = 61 end))
-- the iterator gives another item than the one it leaves in the array
t = setmetatable(fill(600, 0), {__index = function (t, i)
  setmetatable(t, nil); rawset(t, i, -i)
  return i
end})
t[300] = nil
print(mid(t), sum(t))
-- another iterator
local function other (f, t) local s = 0; for i, x in f(t) do s = s + i end return s end
for k = 1, 60 do show(other(ipairs, I)) end
print(other(pairs, {4, 5, 6}))
print(other(function (t) return function (_, i) if i < 3 then return i + 1 end end, t, 0 end, I))

-- checks between the first turn, which comes apart ('s' becomes a float), and the
-- others: the item is still that of the first
local apart = [[local t, o = ...
  local s = 0
  for i, x in ipairs(t) do
    s = s * 0.5 + x
    if i > 1 then s = s + o.x end
  end
  return s
]]
-- in an inlined function: the loop, and library functions that it calls
local function inner (t, n)
  local s = 0
  for i, x in ipairs(t) do s = s + math.max(x, n) end
  return s
end
local function outer (t, n) return inner(t, n) end   -- (a tail call)
do
  local t, r = {3, 1, 4, 1, 5, 9}, 0
  for _, n in ipairs{2, 3, 4, 8, 50, 150} do
    local f, o = load(apart), {x = 1}
    for i = 1, n do f(t, o) end
    o.x = 0.5
    print(n, f(t, o), f(t, o))
  end
  for i = 1, 200 do r = r + inner(t, i % 7) + outer(t, 3) end
  print(r)
end
