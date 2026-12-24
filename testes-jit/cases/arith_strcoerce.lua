local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")
case("arith.strcoerce", function() return "10" + 1, "0x10" * 1, "1e1" - 0, " 7 " // 2, "3" ^ 2, -"2" end)
