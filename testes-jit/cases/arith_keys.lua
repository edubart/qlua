local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("arith.keys", function() local t = {}; t[1.0] = "a"; t[2^53] = "b"; return t[1], math.type(next(t)), t[2^53 | 0] end)

