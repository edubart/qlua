local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("arith.pow", function() return 2 ^ 0.5, (-8) ^ (1/3), 0 ^ 0, 2 ^ -1074 end)
