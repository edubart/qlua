local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
local mi, ma = math.mininteger, math.maxinteger
case("arith.intfloat", function() return 1 == 1.0, 2^53 == 2^53 + 1, ma + 0.0 == ma, ma < ma + 0.0,
  mi <= mi + 0.0, (2^63) > ma, -(2^63) == mi, 1 < 0/0, (0/0) ~= (0/0) end)
