-- tier 2: an integer plus or minus a constant, around the limits of int32
-- (one instruction, from any register) and of the wrap-around of int64
local function sums (n, x)
  local s, y, z = 0, x, x
  for i = 1, n do
    local a, b = i + 2147483647, i - 2147483648
    local c, d = i + 2147483648, i - 2147483649
    local e, f = i - (-2147483648), i + (-2147483649)
    s = s ~ (a * 3 + b * 5 + c * 7 + d * 11 + e * 13 + f * 17)
    y = y + 2147483647; z = z - 2147483648
    s = s + (y ~ z) + (i - 1) * (i + 1)
  end
  return s, y, z
end
print(sums(300, 0))
print(sums(300, math.maxinteger - 5))
print(sums(300, math.mininteger + 5))
local function wrap (n)
  local t = {}
  for i = math.maxinteger - n, math.maxinteger do
    t[#t + 1] = (i + 7) // 1000 + (i - -7) % 1000
  end
  return t[1], t[#t], #t
end
print(wrap(200))
-- the source stays alive beside the sum, and the sum may be a slot in memory
local function many (n)
  local a, b, c, d, e, f, g, h, k = 1, 2, 3, 4, 5, 6, 7, 8, 9
  for i = 1, n do
    a = b + 1; b = c - 2; c = d + 3; d = e - 4; e = f + 5
    f = g - 6; g = h + 7; h = k - 8; k = i + 9
    a = a + i - 1
  end
  return a, b, c, d, e, f, g, h, k
end
print(many(400))
