local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("arith.negzero", function() local z = -0.0; return z, 0.0 == z, 1 / z, z // 1, math.tointeger(z) end)
