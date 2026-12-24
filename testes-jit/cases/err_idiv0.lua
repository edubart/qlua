local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("err.idiv0", function(i) local z = i - i; return i // z end)
