local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local mi, ma = math.mininteger, math.maxinteger
case("arith.minint", function() return mi // -1, mi % -1, mi * -1, -mi, ma + 1 end)
