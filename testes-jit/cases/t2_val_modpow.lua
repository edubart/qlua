-- The remainder of floats by powers of 2, also below 1 and negative, for values whose
-- quotient is tiny, too large, a whole number or no number at all.
local function f(t, n) local o, s = {}, 0.0 for i = 1, n do local a = t[i]; local r = a % 256; local q = a % 0.5; local z = a % -8; o[i] = ("%a %a %a"):format(r, q, z); s = s + 1 end return o end
local inf = 1/0
local vals = {0.0, -0.0, 256.0, -256.0, 512.5, -512.5, 1e-300, -1e-300, 5e-324, -5e-324, inf, -inf, 1e308, -1e308, 2^53+0.0, -2^53, 255.99999999999997, -255.99999999999997, 0.25, -0.25, -8.0, 8.0, 3.75, 1e17, -1e17, 1e300}
for r = 1, 3 do local t = {} for i = 1, 400 do t[i] = vals[(i - 1) % #vals + 1] end print(table.concat(f(t, 400), "\n")) end
