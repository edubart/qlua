local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.tbc", function() local x <close> = 42 end)
