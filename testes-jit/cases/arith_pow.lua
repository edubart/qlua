-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
local mi, ma = math.mininteger, math.maxinteger
case("arith.pow", function() return 2 ^ 0.5, (-8) ^ (1/3), 0 ^ 0, 2 ^ -1074 end)
