local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.local", function() local x; return x + 1 end)
