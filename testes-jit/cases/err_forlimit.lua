local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.forlimit", function() for i = 1, {} do end end)
