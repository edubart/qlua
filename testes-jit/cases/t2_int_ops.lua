-- tier 2: integer mod/idiv (registers, 0/-1 divisors, minint), shifts, wraparound
local mi, ma = math.mininteger, math.maxinteger
local out = {}
local function P(...) local t = table.pack(...); for i = 1, t.n do t[i] = tostring(t[i]) end; out[#out+1] = table.concat(t, ",") end
local ints = {0, 1, -1, 2, -2, 3, -3, 7, -7, 63, 64, 65, -63, -64, -65, mi, ma, mi + 1, ma - 1, 1000000007}
for _, a in ipairs(ints) do
  for _, b in ipairs(ints) do
    local m, d, sl, sr, k1, k2, k3, k4, k5, k6
    local ok1, e1 = pcall(function()
      for i = 1, 3 do m = a % b end
      return m
    end)
    local ok2, e2 = pcall(function()
      for i = 1, 3 do d = a // b end
      return d
    end)
    for i = 1, 3 do
      sl = a << b; sr = a >> b; k1 = a % 7; k2 = a // -3; k3 = a & b; k4 = a | b; k5 = a ~ b; k6 = 5 << a
    end
    local x = a; for i = 1, 3 do x = x * b + i end
    local y = a; for i = 1, 3 do y = b - y end
    local z = a; for i = 1, 3 do z = b % 3 - z end
    local w = b; local ok3, e3 = pcall(function() for i = 1, 3 do w = a // w end return w end)
    local sh = a; for i = 1, 2 do sh = b >> sh end
    local sh2 = a; for i = 1, 2 do sh2 = 1 << sh2 end
    local sh3 = a; for i = 1, 2 do sh3 = sh3 >> 1 end
    P(a, b, ok1, e1, ok2, e2, sl, sr, k1, k2, k3, k4, k5, k6, x, y, z, ok3, e3, sh, sh2, sh3)
  end
end
print(table.concat(out, "\n"))
