-- floats as operands of bit operations in regions: at and beyond the ends of the
-- integer range, NaN, infinities, fractions
local xs = {-2^63, 2^63, -2^63-2048, 2^63-1024, 0/0, 1/0, -1/0, 2^53, -2^53, 0.5, -0.0, 3.0, 1e300, 2^62}
local function f (x) return x & 7 end
local function g (x) return x | 0 end
for r = 1, 3 do for _, x in ipairs(xs) do
  for i = 1, 400 do g(3.0) f(5.0) end
  print(x, pcall(f, x), pcall(g, x), select(2, pcall(function () local s = 0; for i = 1, 300 do local q = i > 250 and x or i / 1; s = s + (q & 3) end return s end)))
end end
