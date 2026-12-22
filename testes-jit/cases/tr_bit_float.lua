-- regions: a bitwise operation with one float operand that has an integer
-- value: converted in registers; one with a fraction, too large or NaN, and
-- strings, in tier 1 (the error with its name and position)
local MX, MN = math.maxinteger, math.mininteger
local function bits (x, j, n)
  local a, b, c, d, e, f, g
  for i = 1, n do
    a = x & 255; b = x | j; c = j ~ x; d = x >> 3; e = x << j; f = x >> j; g = 7 | x
  end
  return a, b, c, d, e, f, g
end
for r = 1, 8 do bits(6.0, 5, 40) end
for _, x in ipairs{0.0, -0.0, 1.0, -1.0, 255.0, 256.0, -257.0, 2^31, 2^32, 2^53, 2^53 + 2, 2^62, 2^63 - 1024, -2^63,
                   2^63, -2^63 - 2048, 2^70, 1/0, -1/0, 0/0, 0.5, -1.5, 2^52 + 0.5, 1e-310, 12, MX, MN, "7", "0x10", "8.0", "2.5"} do
  for _, j in ipairs{0, 1, -3, 63, 64, MX, MN} do
    print(x == x and x or "nan", j, (tostring(select(2, pcall(bits, x, j, 3))):gsub("%-nan", "nan")), select(3, pcall(bits, x, j, 3)))
  end
end
-- (these stay in tier 1: shifts by a float, two floats)
local function rest (x, y, n)
  local a, b, c, d = 0, 0, 0, 0
  for i = 1, n do
    a = a + (1 << x); b = b ~ (i >> x); c = c + (x & y); d = d + (x << y)
  end
  return a, b, c, d
end
for r = 1, 8 do print(rest(r + 0.0, 3.0, 40)) end
print(pcall(rest, 1.5, 2.0, 3)); print(pcall(rest, 1.0, 2.5, 3))
-- the value of the float changes in the loop
local function walk (t, n)
  local s = 0
  for i = 1, n do s = s * 3 + (t[i] & 0xff) end
  return s
end
local t = {}
for i = 1, 40 do t[i] = i * 3.0 end
for r = 1, 8 do walk(t, 40) end
for _, v in ipairs{2.5, 2^63, -2^63, 0/0, 9, "11", {}} do
  t[17] = v
  print((select(2, pcall(walk, t, 40))))
end
-- the result takes the place of the operand, of the other one, or a slot
local function wide (n)
  local a, b, c, d, e, f, g = 1, 2, 3, 4, 5, 6, 7
  local p, q, u, v, w, x, y, z = 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0
  for i = 1, n do
    a = p & a; b = b | q; c = u ~ i; d = v >> e & 15; e = w >> 2; f = x & g; g = y ~ f
    p = p + 1; q = u + a; u = v * 2 // 3; v = w + b; w = x + (c & 7); x = y + (d ~ p); y = z + 1; z = (q | 3) + 0.0
    if z > 1e6 then z = 5.0 end
    if v > 1e6 then v = 9.0 end
  end
  return a, b, c, d, e, f, g, p, q, u, v, w, x, y, z
end
for r = 1, 8 do print(wide(30 + r)) end
