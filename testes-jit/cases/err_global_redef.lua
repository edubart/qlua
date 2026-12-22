local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.global_redef", function() global none; return none end)
