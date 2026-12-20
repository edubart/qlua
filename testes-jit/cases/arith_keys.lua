-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
local mi, ma = math.mininteger, math.maxinteger
case("arith.keys", function() local t = {}; t[1.0] = "a"; t[2^53] = "b"; return t[1], math.type(next(t)), t[2^53 | 0] end)

