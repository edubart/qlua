local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.method", function() local t = {}; return t:nomethod() end)
