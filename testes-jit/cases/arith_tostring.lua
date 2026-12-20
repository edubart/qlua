-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
local mi, ma = math.mininteger, math.maxinteger
case("arith.tostring", function() return 1e15, 1e16, 2^63, -2^63, 0.1, 1/3, 100 // 1.0 end)
