-- regions: arithmetic with constants: x*2 is x+x, x/2^k is x*2^-k, integers
-- modulo or divided by a positive constant take a mask or a shift (powers of
-- 2) or a product.  Around the multiples of each divisor, and at the ends
local nan, inf = 0/0, 1/0
local MX, MN = math.maxinteger, math.mininteger
local function fmt (x)
  if x ~= x then return (string.pack(">d", x):byte(1) >= 128) and "-nan" or "nan" end
  return math.type(x) == "float" and string.format("%a", x) or tostring(x)
end

local divs = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 25, 60, 64, 100, 127, 128, 129, 255,
  256, 641, 1000, 3600, 10000, 65535, 65536, 65537, 86400, 1000003, 1000000007, 2147483647,
  2147483648, 2147483649, 4294967295, 4294967296, 4294967297, 6700417, 1 << 53, (1 << 53) + 1,
  1000000000000000003, (1 << 62) - 1, 1 << 62, (1 << 62) + 1, (1 << 62) + 3, MX // 2, MX // 3,
  MX - 1, MX, -1, -2, -3, -8, MN}
local sum = 0
for _, c in ipairs(divs) do
  local f = assert(load(string.format([[
    return function (t, n)
      local h, q, r = 0, 0, 0
      for i = 1, n do
        local x = t[i]
        q = x // 0x%x; r = x %% 0x%x
        h = h * 31 + q ~ r
      end
      return h, q, r
    end]], c, c)))()
  local t = {}
  for _, m in ipairs{0, 1, 2, 3, 10, MX // c, MX // c - 1, -(MX // c), 1 << 31, 1 << 32, 123456789} do
    for d = -2, 2 do t[#t + 1] = m * c + d end
  end
  for d = 0, 3 do t[#t + 1] = MX - d; t[#t + 1] = MN + d end
  local x = 88172645463325252 ~ c
  for i = 1, 60 do
    x = x ~ x << 13; x = x ~ x >> 7; x = x ~ x << 17
    t[#t + 1] = x >> i % 60; t[#t + 1] = -(x >> (i * 7) % 64)
  end
  for r = 1, 3 do f(t, #t) end
  print(c, f(t, #t))
  for i = 1, #t do  -- each alone: the first difference is seen
    local h, q, r = f({t[i], t[i]}, 2)
    sum = sum * 7 + q * 3 + r
    if i % 9 == 0 then print(t[i], q, r) end
  end
end
print(sum)

-- floats
local vals = {0.0, -0.0, 1.0, -1.5, 3.7, 1e308, -1.7976931348623157e308, 2^-1074, 3 * 2^-1074,
  -5 * 2^-1074, 2^-1022, 2^-1021 + 2^-1070, 1/3, inf, -inf, nan, -nan, 12345.678, 7, -3, 0, MX, MN, (1 << 53) + 1}
local function mulk (x, n)
  local a, b, c, d = 0, 0, 0, 0
  for i = 1, n do
    a = x * 2; b = x * 2.0; c = 2 * x; d = x * -2.0
  end
  return a, b, c, d
end
local pows = {"1", "2", "2.0", "-2", "4", "0.5", "-0.25", "1024", "0x1p1023", "-0x1p1023", "0x1p1022",
  "0x1p-1022", "0x1p-1023", "0x1p-1074", "0x3p-1074", "0x1p100", "1e999", "-1e999", "0", "0.0", "-0.0",
  "3", "3.0", "10", "0.1", "0x1.8p1", "0x1.0000000000001p1", "1 << 40", "65536.0"}
for _, v in ipairs(vals) do
  local s = {}
  for r = 1, 3 do mulk(v, 30) end
  for i, y in ipairs{mulk(v, 3)} do s[i] = fmt(y) end
  print("mul", fmt(v), table.concat(s, " "))
end
for _, p in ipairs(pows) do
  local f = assert(load("return function (x, y, n) for i = 1, n do y = x / (" .. p .. ") end return y end"))()
  local s = {}
  for _, v in ipairs(vals) do
    f(v, 0.5, 40)
    s[#s + 1] = fmt(f(v, 0.5, 3))
  end
  print("div", p, table.concat(s, " "))
end

-- results and operands in one register, in others, and in slots
local function chain (n)
  local a, b, c, d, e, f, g = 1, -2, 3, -4, 5, -6, 7
  local p, q, u, v, w, x, y, z = 0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5, 7.5
  for i = 1, n do
    a = a // 3 + i; b = c % 10 - b; c = (c - 77) % 16; d = d // 8 - e; e = f % 7 + 1
    f = (g * 5) // 60; g = (a * 1000 - b) % 1000003
    p = p / 4 + q; q = u * 2; u = (v + w) / 2; v = x * 2.0 - v; w = y / 8 + z; x = 2 * z
    y = p / 0.5 - w; z = (z + u) / 1024
  end
  return a, b, c, d, e, f, g, p, q, u, v, w, x, y, z
end
for r = 1, 8 do print(chain(20 + r)) end
