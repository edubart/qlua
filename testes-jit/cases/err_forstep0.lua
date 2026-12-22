local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.forstep0", function() for i = 1, 10, 0 do end end)
