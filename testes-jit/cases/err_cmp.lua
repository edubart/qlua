local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.cmp", function() return {} < 1 end)
