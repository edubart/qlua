local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.concat", function() local t = {}; return "a" .. t end)
