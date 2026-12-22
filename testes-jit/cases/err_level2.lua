local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.level2", function() error("lvl2", 2) end)
