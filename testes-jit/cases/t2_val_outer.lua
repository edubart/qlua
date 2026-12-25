-- the value compiler: an integer in an outer variable as a divisor is a constant
-- after a check ('vouter'); floor(x / y) of integers is an integer division
-- ('vfloordiv'), but not beyond 2^53
local floor = math.floor
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do
    t[i] = math.type(t[i]) == "float" and ("%.17g f"):format(t[i]) or tostring(t[i])
  end
  print(table.concat(t, " "))
end

local BASE = 1000
local function split (x, n)
  local q, r, s, u, v = 0, 0, 0, 0.0, 0
  for i = 1, n do
    q = floor(x / BASE); r = x - q * BASE
    s = s + r + x % BASE + x // BASE; u = u + (x + 0.5) % BASE + x / BASE
    v = v + BASE - i
    x = x + 12345
  end
  return q, r, s, u, v
end
show(split(5, 300)); show(split(-1234567, 300))
for _, b in ipairs{7, 1024, 1, -3, 1000.0, 2.5, 1 << 40, (1 << 53) + 1, 1000} do  -- another one
  BASE = b; show(split(98765, 200)); show(split(-98765, 200))
end
BASE = 0  -- (no float is an integer then)
show(pcall(split, 5, 100))

-- changed by the loop, in it or in one inside
local STEP = 3
local function changes (n)
  local s = 0
  for i = 1, n do
    s = s + i // STEP + floor(i / STEP)
    if i % 50 == 0 then STEP = STEP + 1 end
    for j = 1, 2 do s = s + j % STEP end
  end
  return s
end
show(changes(300)); show(changes(300))

-- constants and variables; quotients next to integers and beyond 2^53
local function floors (x, y, n)
  local a, b, c, d = 0, 0, 0, 0
  for i = 1, n do
    a = floor(x / 7); b = floor(x / y); c = floor(x / -7); d = floor(x / 0.5)
  end
  return a, b, c, d
end
local M = 1 << 53
for i = 1, 3 do show(floors(12345 + i, 11, 100)) end
for _, x in ipairs{0, 6, 7, -7, -8, M, M - 1, -M, -M + 1, M + 1, M + 3, -M - 1, -M - 3, M * 7 + 6, -(M * 7) - 1} do
  show(x, floors(x, 11, 100)); show(x, floors(x, -11, 100)); show(x, floors(11, x | 1, 100))
end

-- a function inside of the loop; the check of a zero comes with the quotient
local function half (x) return floor(x / BASE) end
BASE = 2
local function calls (n)
  local s = 0
  for i = 1, n do s = s + half(i) + floor(i / (i % 5 + 1)) end
  return s
end
show(calls(200)); BASE = 3; show(calls(200))
show(pcall(floors, 1, 0, 100))
