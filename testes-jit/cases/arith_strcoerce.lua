-- from jitdiff_cases.lua (design-semantics); run by diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
gx = nil
local up = nil
local mi, ma = math.mininteger, math.maxinteger
case("arith.strcoerce", function() return "10" + 1, "0x10" * 1, "1e1" - 0, " 7 " // 2, "3" ^ 2, -"2" end)
