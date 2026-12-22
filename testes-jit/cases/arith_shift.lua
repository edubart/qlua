local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("arith.shift", function() local s = 64; return 1 << s, 1 << 63, -1 >> 1, 1 >> -1, 2 >> -s, 3 << -1 end)
