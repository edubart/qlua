local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("arith.immcmp", function(i) local f = i + 0.5; return f < 2, f <= 2, f > 2, f >= 2, f == 2, i == 2.0 end)
