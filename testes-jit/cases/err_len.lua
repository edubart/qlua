local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.len", function() local n = 3; return #n end)
