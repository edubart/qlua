-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
local mi, ma = math.mininteger, math.maxinteger
case("arith.negzero", function() local z = -0.0; return z, 0.0 == z, 1 / z, z // 1, math.tointeger(z) end)
