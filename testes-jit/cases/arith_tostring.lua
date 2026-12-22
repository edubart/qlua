local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("arith.tostring", function() return 1e15, 1e16, 2^63, -2^63, 0.1, 1/3, 100 // 1.0 end)
