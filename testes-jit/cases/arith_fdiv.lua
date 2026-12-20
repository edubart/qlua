-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
local mi, ma = math.mininteger, math.maxinteger
case("arith.fdiv", function(i) local z = i - i; return 1 / z, -1 / z, (z / z) ~= (z / z), 0.0 // 0.0 end)
