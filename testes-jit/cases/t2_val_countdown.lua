-- Loops whose arrays are read by the count that is left, not by the index: only the ways
-- out need the index then, and make it from the last value and that count.

-- leaves in the middle (an item of 'at' leads to a string): tier 1 goes on from there
local function pick (a, at, t, n)
  local s = 0.0
  for i = 1, n do s = s + a[i] * t[at[i]] end
  return s
end
-- ... with a constant last value
local function pick12 (a, at, t)
  local s = 0.0
  for i = 1, 12 do s = s + a[i] * t[at[i]] end
  return s
end
-- ... and more values than registers: the count or the last value is in memory
local function many (a, b, c, d, e, at, t, m, n)
  local s = 0.0
  for i = m, n do
    s = s + a[i] * b[i] + c[i] * d[i] - e[i] * t[at[i]]
  end
  return s
end
-- another index: before or after what the loop does not change; far away
local function rows (a, w, y, n)
  local s = 0.0
  for i = 1, n do s = s + a[(y - 1) * w + i] - 0.5 * a[i + w] end
  return s
end
local far = 1 << 28
local function shifted (a, m, n)
  local s = 0.0
  for i = m, n do s = s + a[i - far] end
  return s
end
-- stores, and reads next to them
local function smooth (a, b, m, n)
  for i = m, n do b[i] = 0.25 * a[i - 1] + 0.5 * a[i] + 0.25 * a[i + 1] end
end
-- the index is needed as well
local function both (a, n)
  local s = 0.0
  for i = 1, n do s = s + a[i] * i end
  return s
end
-- the last value of a loop is the index of the one around it
local function triangle (a, b, n)
  local s = 0.0
  for i = 1, n do
    for j = 1, i do s = s + a[j] * b[i] end
  end
  return s
end
-- other steps, and an array that is another one in each turn
local function steps (a, rows, n)
  local s = 0.0
  for i = n, 1, -1 do s = s + a[i] end
  for i = 1, n, 2 do s = s - a[i] end
  for i = 1, #rows do local r = rows[i]; s = s + r[i] end
  return s
end
-- it goes on after a 'break', where the index was copied
local function find (a, x, n)
  local at = 0
  for i = 1, n do if a[i] > x then at = i; break end end
  return at
end

local n = 20
local a, b, at, t, m = {}, {}, {}, {}, {}
for i = 1, 3 * n do a[i] = i * 0.5; b[i] = 1.0 / i end
for i = 1, n do
  at[i] = i % 4 + 1; t[i] = i + 0.25
  m[i] = {}
  for j = 1, n do m[i][j] = i * 0.5 + j end
end
for r = 1, 60 do
  pick(a, at, t, n); pick12(a, at, t); many(a, b, a, b, a, at, t, 2, n)
  rows(a, 10, r % 3 + 1, 9); shifted(a, far + 1, far + n); smooth(a, b, 2, n)
  both(a, n); triangle(a, b, n); steps(a, m, n); find(a, r % 9 + 0.1, n)
end
print(rows(a, 10, 3, 9), shifted(a, far + 3, far + n), both(a, n), triangle(a, b, n))
print(steps(a, m, n), find(a, 3.1, n), find(a, 1e9, n))
smooth(a, b, 3, n)
for i = 1, n do io.write(string.format("%.6f ", b[i])) end
print()
for k = 1, 12, 3 do
  local old = at[k]
  at[k] = 9; t[9] = "2.5"
  print(k, pick(a, at, t, n), pick12(a, at, t), many(a, b, a, b, a, at, t, 1, n))
  t[9] = false
  print(select(2, pcall(pick, a, at, t, n)))
  at[k] = old
end
