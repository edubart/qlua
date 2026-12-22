local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.callnil", function() local f; f() end)
