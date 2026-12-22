local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local up = nil
case("err.upval", function() return up.field end)
