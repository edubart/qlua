-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
local mi, ma = math.mininteger, math.maxinteger
case("arith.k", function(i) return i + 2.5, i * 3, i - 7, i % 3, i // 2, i / 2, i ^ 2, i & 6, i | 1, i ~ 5 end)
