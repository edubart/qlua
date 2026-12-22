local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.idivk0", function(i) return i // 0 end)
