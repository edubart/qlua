-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
local mi, ma = math.mininteger, math.maxinteger
case("arith.fmod", function() return 5.5 % -2, -5.5 % 2, 5 % -2, -5 % 2, 3 % math.huge, -3 % math.huge end)
