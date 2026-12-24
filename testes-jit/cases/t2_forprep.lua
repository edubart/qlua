-- Loops over integers in loops: the start of an inner loop with step 1 keeps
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
