local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.callfield", function() local t = {}; t.g() end)
