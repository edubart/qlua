-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
local mi, ma = math.mininteger, math.maxinteger
case("arith.shift", function() local s = 64; return 1 << s, 1 << 63, -1 >> 1, 1 >> -1, 2 >> -s, 3 << -1 end)
