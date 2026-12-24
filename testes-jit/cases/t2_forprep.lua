-- Loops over integers in loops: the start of an inner loop with step 1 or -1 keeps
-- its count and index in registers; limits and starts of all kinds.
local maxi, mini = math.maxinteger, math.mininteger
local function nest (n, m, d)
  local s, c = 0, 0
  for i = 1, n do
    for j = i, m do s = s + j * i; c = c + 1 end
    for j = 1, i do s = s + j - d end
    for j = m, m do s = s + j end
    for j = m + 1, m do c = c + 1000 end
  end
  return s, c
end
local function two (lo, hi)  -- (few turns only)
  local c, last = 0, nil
  for r = 1, 3 do
    for j = lo, hi do c = c + 1; last = j; if c > 50 then break end end
  end
  return c, last
end
local function steps (n, st)  -- not always the constant 1
  local s = 0
  for i = 1, n do for j = 1, 9, st or 1 do s = s + i * j end end
  return s
end
local function regs (n, a, b, c, d, e)  -- more values than registers
  local s = 0
  for i = 1, n do
    a = a + i; b = b + a; c = c + b; d = d + 1; e = e + d
    for j = a - 2, a + 2 do s = s + j * b + c - d + e; for k = j, j + 1 do s = s + k - a * b end end
    s = s + a + b + c + d + e
  end
  return s, a, b, c, d, e
end
for _ = 1, 100 do nest(9, 12, 1); two(1, 5); two(5, 1); steps(5); steps(5, 2); regs(9, 1, 2, 3, 4, 5) end
print(nest(9, 12, 1)); print(nest(3, 1, 1)); print(nest(0, 1, 1)); print(nest(4, 7, 0.5))
print(nest(5, 7.5, 1)); print(pcall(nest, 5, "7", 1)); print(nest(3, 4, maxi))
print(two(maxi - 2, maxi)); print(two(mini, mini + 2)); print(two(maxi, mini)); print(two(mini, maxi))
print(two(1, 5.7)); print(two(1.0, 3)); print(two(1, math.huge)); print(two(1, 0/0)); print(pcall(two, 1, nil))
print(steps(5), steps(5, 2), steps(5, 3.0), steps(5, false), steps(5, -1), pcall(steps, 5, 0))
print(regs(9, 1, 2, 3, 4, 5)); print(regs(9, 1.5, 2, 3, 4, 5))

-- the same downwards
local function dnest (n, m, d)
  local s, c = 0, 0
  for i = n, 1, -1 do
    for j = m, i, -1 do s = s + j * i; c = c * 3 + j end
    for j = i, 1, -1 do s = s * 3 + j - d; if j == 2 then c = c + 1 end end
    for j = m, m, -1 do s = s + j end
    for j = m, m + 1, -1 do c = c + 1000 end
    s = s % 1000003; c = c % 1000003
  end
  return s, c
end
local function dtwo (hi, lo)
  local c, last = 0, nil
  for r = 1, 3 do
    for j = hi, lo, -1 do c = c + 1; last = j; if c > 50 then break end end
  end
  return c, last
end
local function dsteps (n, st)
  local s = 0
  for i = 1, n do for j = 9, 1, st or -1 do s = s * 3 + i * j end end
  return s
end
local function dregs (n, a, b, c, d, e)
  local s = 0
  for i = 1, n do
    a = a + i; b = b + a; c = c + b; d = d + 1; e = e + d
    for j = a + 2, a - 2, -1 do s = s + j * b + c - d + e; for k = j, j - 1, -1 do s = s * 3 + k - a * b end end
    s = (s + a + b + c + d + e) % 1000003
  end
  return s, a, b, c, d, e
end
local function lens (ts, n)  -- of tables that are fields, also of other types
  local s = 0
  for r = 1, n do
    for i = #ts, 1, -1 do
      local t = ts[i]
      for k = #t.list, 1, -1 do s = s * 3 + #t.list + k; if t.list[k] == r then t.list[#t.list] = nil end end
      s = s % 1000003
    end
  end
  return s
end
local function lists ()
  local ts = {}
  for i = 1, 6 do ts[i] = {list = {}}; for k = 1, i - 1 do ts[i].list[k] = k * i end end
  return ts
end
for _ = 1, 100 do dnest(9, 12, 1); dtwo(5, 1); dtwo(1, 5); dsteps(5); dsteps(5, -2); dregs(9, 1, 2, 3, 4, 5); lens(lists(), 9) end
print(dnest(9, 12, 1)); print(dnest(3, 1, 1)); print(dnest(0, 1, 1)); print(dnest(4, 7, 0.5))
print(dnest(5, 7.5, 1)); print(pcall(dnest, 5, "7", 1)); print(dnest(3, 4, maxi))
print(dtwo(mini + 2, mini)); print(dtwo(maxi, maxi - 2)); print(dtwo(mini, maxi)); print(dtwo(maxi, mini))
print(dtwo(5, 1.7)); print(dtwo(3.0, 1)); print(dtwo(1, -math.huge)); print(dtwo(1, 0/0)); print(pcall(dtwo, 1, nil))
print(dsteps(5), dsteps(5, -2), dsteps(5, -3.0), dsteps(5, false), dsteps(5, 1), pcall(dsteps, 5, 0))
print(dregs(9, 1, 2, 3, 4, 5)); print(dregs(9, 1.5, 2, 3, 4, 5))
do
  local ts = lists()
  print(lens(ts, 9)); ts[3].list = "abc"; print(pcall(lens, ts, 9))
  ts = lists(); ts[4].list = setmetatable({}, {__len = function () return 3 end}); print(lens(ts, 9))
  ts = lists(); ts[2].list = nil; print(pcall(lens, ts, 9))
end
