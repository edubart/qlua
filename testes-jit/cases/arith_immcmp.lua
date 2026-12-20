-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
local mi, ma = math.mininteger, math.maxinteger
case("arith.immcmp", function(i) local f = i + 0.5; return f < 2, f <= 2, f > 2, f >= 2, f == 2, i == 2.0 end)
