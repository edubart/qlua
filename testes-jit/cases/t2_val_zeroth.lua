-- Items of one type that the first turn finds outside the array part (index 0, -1): the
-- same check looks in both places.  Then ones of another type, or none, in both.
local function row (prev, cur, n)
  for j = 1, n do
    local best = prev[j - 1]
    if prev[j] < best then best = prev[j] end
    cur[j] = best + cur[j - 1]
  end
  return cur[n]
end
local function count (prev, cur, n)  -- integers
  for j = 1, n do cur[j] = (prev[j - 1] + cur[j - 1] * 3) % 1000 end
  return cur[n]
end
local function sum (t, from, n)  -- the item may be nil
  local s = 0.0
  for j = from, n do
    local x = t[j - 1]
    s = s + (x or 0.25)
  end
  return s
end
local function add (t, from, n)
  local s = 0.0
  for j = from, n do s = s + t[j - 1] end
  return s
end
local function add2 (t, from, n)
  local s = 0.0
  for j = from, n do s = s + t[j - 1] end
  return s
end  -- (what one has learned the other has not)

local n = 12
local function floats () local t = {} for i = 1, n do t[i] = i % 5 + 0.5 end t[0] = 9.5 return t end
local function ints () local t = {} for i = 1, n do t[i] = i % 5 + 1 end t[0] = 9 return t end
local a, b, c, d = floats(), floats(), ints(), ints()
for r = 1, 80 do
  row(a, b, n); count(c, d, n); sum(a, 1, n); add(a, 1, n); add2(a, 1, n)
  a[0] = r % 3 + 0.5
end
print(row(a, b, n), count(c, d, n), sum(a, 1, n), add(a, 1, n))
-- another type: in the hash part, then in the array
a[0] = 7; print(add(a, 1, n)); a[0] = "8"; print(add(a, 1, n)); a[0] = 1.5
a[4] = 7; print(add2(a, 1, n)); a[4] = "8"; print(add2(a, 1, n)); a[4] = 1.5
c[0] = 2.5; print(count(c, d, n)); c[0] = 2; c[3] = 2.5; print(count(c, d, n)); c[3] = 1
-- none: in the hash part, in the array, after it
a[0] = nil; print(sum(a, 1, n), (pcall(add, a, 1, n))); a[0] = 1.5
a[4] = nil; print(sum(a, 1, n), (pcall(add, a, 1, n))); a[4] = 1.5
print(sum(a, -3, n + 5), (pcall(add, a, 1, n + 5)))
setmetatable(a, {__index = function (_, k) return k + 0.125 end})
print(sum(a, -3, n + 5), add(a, -3, n + 5))
print(row(a, b, n), count(c, d, n), sum(a, 1, n), add(a, 1, n))
