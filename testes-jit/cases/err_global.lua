local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
case("err.global", function() return gx.y end)
