local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.cmp2", function() return 1 < "2" end)
