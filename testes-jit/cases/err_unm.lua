local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.unm", function() local t = {}; return -t end)
