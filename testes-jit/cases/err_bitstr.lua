local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.bitstr", function() local s = "a"; return s ~ 1 end)
