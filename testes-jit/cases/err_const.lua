local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.const", function() return ("x") & 1 end)
