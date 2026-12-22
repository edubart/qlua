local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.field", function() local t = {}; return t.a.b end)
