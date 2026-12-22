-- regions: a float compared with an integer, both in registers, the integer
-- converted when it is exact as a float (at most 53 bits), else in tier 1:
-- every operator, both orders, both senses, constants, operands in slots
local nan, inf, B = 0/0, 1/0, 2^53
local IB = 1 << 53
local ints = {0, 1, -1, 7, IB - 1, IB, IB + 1, IB + 2, IB + 3, -IB + 1, -IB, -IB - 1,
  -IB - 2, -IB - 3, math.maxinteger, math.maxinteger - 1, math.mininteger, math.mininteger + 1}
local flts = {0.0, -0.0, 0.5, -0.5, 1.0, -1.0, 7.0, B - 1, B, B + 2, B + 4, -B + 1, -B, -B - 2, -B - 4,
  2^62, 2^63, -2^63, -2^63 - 2048, inf, -inf, nan, -nan, 1e-310}

-- 'a' first in every test: called with the types (float, integer) and
-- (integer, float), a copy of the function for each
local src = [[
local a, b, n = ...
return function (a, b, n)
  local c, k = 0, 0
  for i = 1, n do
    k = 0
    if a < b then k = k | 1 end
    if a <= b then k = k | 2 end
    if a > b then k = k | 4 end
    if a >= b then k = k | 8 end
    if a == b then k = k | 16 end
    if a ~= b then k = k | 32 end
    if not (a < b) then k = k | 64 end
    if not (a <= b) then k = k | 128 end
    if not (a > b) then k = k | 256 end
    if not (a >= b) then k = k | 512 end
    if not (a == b) then k = k | 1024 end
    if not (a ~= b) then k = k | 2048 end
    k = k | (a < b and 4096 or 8192) | (a <= b and 16384 or 32768)
    c = c + k
  end
  return k, c
end]]
local fi, jf = load(src)(), load(src)()
for r = 1, 8 do fi(0.5, 3, 40); jf(3, 0.5, 40) end  -- (compiled for these)
for _, f in ipairs(flts) do
  local s = {}
  for _, i in ipairs(ints) do
    local k, c = fi(f, i, 3)
    local k1, c1 = jf(i, f, 3)
    s[#s + 1] = string.format("%x:%d %x:%d", k, c, k1, c1)
  end
  print(string.format("%.17g", f), table.concat(s, " "))
end

-- constants: a float with integers too large for an immediate operand, on
-- both sides of 2^53; an integer with floats
local function konst (x, j, n)
  local k = 0
  for i = 1, n do
    k = 0
    if x == 100000 then k = k | 1 end
    if x ~= 100000 then k = k | 2 end
    if x == 9007199254740992 then k = k | 4 end
    if x == 9007199254740993 then k = k | 8 end
    if x ~= 9007199254740993 then k = k | 16 end
    if x == -9007199254740993 then k = k | 32 end
    if x == 9223372036854775807 then k = k | 64 end
    if j == 0.5 then k = k | 128 end
    if j == 9007199254740992.0 then k = k | 256 end
    if j ~= 9007199254740992.0 then k = k | 512 end
    if j < 0.5 then k = k | 1024 end
    if j >= 9007199254740992.0 then k = k | 2048 end
    if j <= -9007199254740992.0 then k = k | 4096 end
    if 100000 < x then k = k | 8192 end
    if 9007199254740993 <= x then k = k | 16384 end
  end
  return k
end
for r = 1, 8 do konst(0.5, 3, 40) end
for _, f in ipairs(flts) do
  local s = {}
  for _, i in ipairs(ints) do s[#s + 1] = string.format("%x", konst(f, i, 2)) end
  print(string.format("%.17g", f), table.concat(s, " "))
end
print(konst(100000.0, 0, 2), konst(100000.5, 0, 2))

-- the values change in the loop, over both borders
local function cross (x, j, d, n)
  local s = 0
  for i = 1, n do
    if x < j then s = s + i end
    if j <= x then s = s * 3 % 1000003 end
    if x == j then s = s ~ 5 end
    j = j + d
  end
  return s, j
end
for r = 1, 12 do
  print(cross(B, IB - 20, 1, 40)); print(cross(-B, -IB + 20, -1, 40))
  print(cross(B + 2.0, IB - 20, 1, 40)); print(cross(nan, IB - 20, 1, 40))
end

-- more live values than registers: operands of either type in their slots
local function wide (n)
  local a, b, c, d, e, f, g = 1, 2, 3, 4, 5, 6, 7
  local p, q, u, v, w, x, y, z, o = 0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5, 8.5
  local r = 0
  for i = 1, n do
    if a < p then r = r + 1 end
    if q >= b then r = r + 2 end
    if u == c then r = r + 4 end
    if not (d <= v) then r = r + 8 end
    if w > e then r = r + 16 end
    if f ~= x then r = r + 32 end
    if y < g then r = r + 64 end
    if z <= a or o == i then r = r + 128 end
    a, b, c, d, e, f, g = b + 1, c + i, d - 1, e + 2, f + 1, g + 1, a + 3
    p, q, u, v, w, x, y, z, o = q + 1, u + 0.5, v, w + 2, x + 1, y * 1.25, z + 1.5, o + 1, p + 0.5
  end
  return r, a, b, c, d, e, f, g, p, q, u, v, w, x, y, z, o
end
for r = 1, 6 do print(wide(60)) end

-- in an inlined function, and as the condition of a loop
local function less (x, y) return x < y end
local function whiles (x, m, n)
  local c, k = 0, 0
  while x < m do x = x + 0.75; c = c + 1 end
  repeat x = x - 0.5; c = c + 1 until x <= n
  for i = 1, 9 do
    if less(x, i) then k = k + 1 end
    if less(i, x) then k = k + 100 end
  end
  return x, c, k
end
for r = 1, 40 do local x, c, k = whiles(r / 4, 20, 3); if r % 8 == 0 then print(x, c, k) end end
print(whiles(IB // 4 - 4.0, IB // 4 - 1, IB // 4 - 9))
