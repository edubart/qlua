local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("arith.fmod", function() return 5.5 % -2, -5.5 % 2, 5 % -2, -5 % 2, 3 % math.huge, -3 % math.huge end)
