local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local up = nil
case("err.upvalcall", function() return up() end)
