-- more than 63 open values in one frame (t2.val.openmax): the sets of a frame's slots
-- have 64 bits, so the tables that 'ways' returns last were lost where its two ways meet
local u = 0
local function ways (x)
  local p, q, r = {x}, {x + 1}, {x + 2}
  if x % 3 == 0 then u = u + 1 return 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, p, q, r else u = u + 2 return 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, r, q, p end
end
local function sum (...)
  local n = select("#", ...)
  local q, r = select(n - 1, ...)
  return q[1] * 7 + r[1] * 11 + n
end
local s = 0
local function run (x)
  local a, b, c = {x}, x + 1, {x + 3}
  local v = sum(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, ways(x))
  return v + a[1] + b + c[1]
end
for i = 1, 300 do
  s = (s + run(i)) % 1000003
  if i % 50 == 0 then print(i, s, u) end
end
