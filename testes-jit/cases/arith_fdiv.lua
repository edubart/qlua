local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("arith.fdiv", function(i) local z = i - i; return 1 / z, -1 / z, (z / z) ~= (z / z), 0.0 // 0.0 end)
