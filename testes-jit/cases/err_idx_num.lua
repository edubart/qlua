local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.idx_num", function() local n = 3; return n.x end)
