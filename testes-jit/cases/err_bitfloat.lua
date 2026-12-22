local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.bitfloat", function() local f = 1.5; return f | 1 end)
