-- Bit operations in loops: shifts by an amount that is no constant, and floats
-- and mixed numbers whose value is an integer.
local function shifts(n, a, b)
  local s = 0
  for i = 1, n do
    s = s + (a << (i - b)) ~ (a >> (i - b)) + (1 << (i & 63)) + (i << 65) + (i >> -3)
    s = s ~ ~i
  end
  return s
end
print(shifts(200, 0x123456789abcdef, 100), shifts(70, -1, 0), shifts(9, 3, math.mininteger))

-- more values than registers: operands in memory
local function many(n, a, b, c, d, e, f)
  local p, q, r, s = 1, 2, 3, 4
  for i = 1, n do
    p = (p << a) ~ (q >> b); q = (q << c) + (r >> d); r = r ~ (s << e); s = s + (p >> f)
    a, b, c, d, e, f = b, c, d, e, f, a
  end
  return p, q, r, s
end
print(many(50, 1, 2, 3, 4, 5, 6), many(7, -1, 64, 63, 0, 5, -64))

local function floats(n, d)
  local s, c = 0, 0.0
  for i = 1, n do
    local q = (i - i % d) / d
    s = s + (q & 15) + (q >> 3) + (q | 1) % 3 + (q ~ i) + ~q + (2.0 << q)
    c = c * 0.5 + q
  end
  return s, c
end
print(floats(100, 2))
print(pcall(floats, 100, 1.5))

local function mixed(t, n)
  local s = 0
  for i = 1, n do s = s + (t[i] & 7) + (t[i] << 1) end
  return s
end
local t = {}
for i = 1, 64 do t[i] = i % 4 == 0 and i * 1.0 or i end
for _ = 1, 20 do mixed(t, 64) end
print(mixed(t, 64))
for _, v in ipairs { 2^53 + 1 | 0, math.maxinteger, 2^63, 0.5, 0/0, "8", "x", -2^63 } do
  t[60] = v; print(v, pcall(mixed, t, 64))
  t[60] = 60
end
print(pcall(function () local s = 0 for i = 1, 9 do s = s + (i & 1.5) end return s end))
