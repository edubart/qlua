local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.forinit", function() for i = "x", 2 do end end)
