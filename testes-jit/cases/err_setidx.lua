local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.setidx", function() local n = 3; n.x = 1 end)
